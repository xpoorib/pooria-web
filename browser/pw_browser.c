/* The POORIA virtual machine as a WebAssembly reactor.
 *
 * The page loads a .pbc file compiled by the ordinary compiler; it is checked
 * by the upstream loader and verifier and executed by the upstream VM, all
 * unmodified. The VM stays alive between browser events: the JavaScript host
 * queues an event and calls pw_pump, which runs the exported POORIA function
 * Browser.pump. The host offers one import, pw_host(op, argument) -> Text.
 */
#include "pw_native.h"
#include "bc.h"
#include "binio.h"
#include "fs.h"
#include "http.h"
#include "net.h"

#define IMPORT(n) __attribute__((import_module("pooria_web"), import_name(n)))
#define EXPORT(n) __attribute__((export_name(n)))

/* host() leaves its result with the host and returns the length (-1: error,
 * described by the result); take() copies it into our memory. */
IMPORT("host") int host_call(const char *op, int nop, const char *arg, int narg);
IMPORT("take") int host_take(char *dst, int n);

static Image *image;
static VM *vm;
static int pump_module = -1, pump_proto = -1;

static Value n_host(VM *v, Value *args, int argc) {
  Str *op, *arg;
  if (!pw_arg_text(v, args, argc, 0, "pw_host", &op) || !pw_arg_text(v, args, argc, 1, "pw_host", &arg)) return val_nil();
  int n = host_call(op->bytes, op->len, arg->bytes, arg->len);
  int failed = n < 0;
  char *buf = malloc((size_t)(failed ? 1024 : n) + 1);
  if (!buf) { vm_raise_msg(v, "browser", "out of memory"); return val_nil(); }
  n = host_take(buf, failed ? 1024 : n);
  buf[n] = 0;
  Value out = val_nil();
  if (failed) vm_raise_msg(v, "browser", "%s", buf);
  else out = pw_text(v, buf, (size_t)n);
  free(buf);
  return out;
}
static Value n_absent(VM *v, Value *args, int argc) {
  (void)args; (void)argc;
  vm_raise_msg(v, "browser", "this function needs a server; it is not available in the browser");
  return val_nil();
}
static const NativeEntry HOST = {"pw_host", n_host, 2};
static const NativeEntry ABSENT = {"unavailable", n_absent, -1};

const NativeEntry *native_find(const char *name) {
  const NativeEntry *e;
  if (strcmp(name, "pw_host") == 0) return &HOST;
  if (strncmp(name, "pw_as_", 6) == 0) return &pw_as_entry;
  if ((e = pw_common_find(name))) return e;
  if ((e = por_core_native_find(name))) return e;
  return &ABSENT;
}

/* Returns NULL, or a message valid until the next call. */
static char *last_error;
static const char *fail(char *err, const char *fallback) {
  free(last_error);
  last_error = err ? err : strdup(fallback);
  return last_error;
}

EXPORT("pw_alloc") void *pw_alloc(int n) { return malloc((size_t)n); }

EXPORT("pw_start") const char *pw_start(uint8_t *pbc, int n) {
  char *err = NULL;
  image = pbc_load(pbc, (size_t)n, &err);
  free(pbc);
  if (!image) return fail(err, "not a valid .pbc program");
  if (!(vm = vm_create(image, &err))) return fail(err, "cannot start the program");
  for (int m = 0; m < image->n_modules; m++)
    if (strcmp(image->modules[m].name, "Browser") == 0) pump_module = m;
  for (int p = 0; p < image->n_protos; p++)
    if (strcmp(image->protos[p].name, "pw_browser_pump") == 0) pump_proto = p;
  if (vm_run_program(vm, &err) != 0) return fail(err, "the program stopped with an error");
  return NULL;
}

EXPORT("pw_pump") const char *pw_pump(void) {
  char *err = NULL;
  if (!vm || pump_module < 0 || pump_proto < 0) return NULL;
  if (vm_run_snippet(vm, pump_module, pump_proto, &err) != 0) return fail(err, "the event loop failed");
  return NULL;
}

/* ---- memory file for json.c (see pw_sys.c for the native one) ------------ */
typedef struct { char *p; size_t len, cap, at; } Mem;
static ssize_t mem_write(void *c, const char *s, size_t n) {
  Mem *m = c;
  if (m->at + n > m->cap) {
    size_t cap = (m->at + n) * 2 + 256;
    char *p = realloc(m->p, cap);
    if (!p) return 0;
    m->p = p;
    m->cap = cap;
  }
  memcpy(m->p + m->at, s, n);
  m->at += n;
  if (m->at > m->len) m->len = m->at;
  return (ssize_t)n;
}
static ssize_t mem_read(void *c, char *s, size_t n) {
  Mem *m = c;
  if (n > m->len - m->at) n = m->len - m->at;
  memcpy(s, m->p + m->at, n);
  m->at += n;
  return (ssize_t)n;
}
static int mem_seek(void *c, off_t *off, int whence) {
  Mem *m = c;
  off_t base = whence == SEEK_SET ? 0 : whence == SEEK_CUR ? (off_t)m->at : (off_t)m->len;
  if (base + *off < 0 || (size_t)(base + *off) > m->len) return -1;
  m->at = (size_t)(base + *off);
  *off = (off_t)m->at;
  return 0;
}
static int mem_close(void *c) { free(((Mem *)c)->p); free(c); return 0; }
FILE *pw_tmpfile(void);
FILE *pw_tmpfile(void) {
  Mem *m = calloc(1, sizeof *m);
  cookie_io_functions_t io = {mem_read, mem_write, mem_seek, mem_close};
  return m ? fopencookie(m, "w+", io) : NULL;
}
