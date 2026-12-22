/* Native registry and helpers shared by the POORIA Web host primitives. */
#include "pw_native.h"
#include <ctype.h>

/* pw_as_*(v as Any) as T: gives an Any its record type back. The VM looks up
 * record fields by name and checks every access, so a wrong cast raises at the
 * first field use; it cannot corrupt memory. */
static Value n_as(VM *vm, Value *args, int argc) {
  (void)vm;
  return argc > 0 ? args[0] : val_nil();
}
const NativeEntry pw_as_entry = {"pw_as", n_as, 1};

#ifndef __wasi__ /* the browser build has its own table: browser/pw_browser.c */
const NativeEntry *native_find(const char *name) {
  const NativeEntry *e;
  if (strncmp(name, "pw_as_", 6) == 0) return &pw_as_entry;
  if (strncmp(name, "pw_", 3) == 0) {
    if ((e = pw_http_find(name))) return e;
    if ((e = pw_crypto_find(name))) return e;
    if ((e = pw_common_find(name))) return e;
    return pw_sys_find(name);
  }
  if (strncmp(name, "pf_pooriadb_", 12) == 0) return pf_pooriadb_find(name);
  return por_core_native_find(name);
}
#endif

static int bad(VM *vm, const char *fn, int i, const char *want) {
  vm_raise_msg(vm, "fault", "%s: argument %d must be %s", fn, i + 1, want);
  return 0;
}

int pw_arg_text(VM *vm, Value *args, int argc, int i, const char *fn, Str **out) {
  if (i >= argc || !is_obj(args[i], OBJ_STR)) return bad(vm, fn, i, "Text");
  *out = (Str *)args[i].o;
  return 1;
}
int pw_arg_cstr(VM *vm, Value *args, int argc, int i, const char *fn, Str **out) {
  if (!pw_arg_text(vm, args, argc, i, fn, out)) return 0;
  if (memchr((*out)->bytes, 0, (size_t)(*out)->len))
    return bad(vm, fn, i, "Text without NUL");
  return 1;
}
int pw_arg_int(VM *vm, Value *args, int argc, int i, const char *fn, int64_t *out) {
  if (i >= argc || args[i].tag != VAL_INT) return bad(vm, fn, i, "Int");
  *out = args[i].i;
  return 1;
}
int pw_arg_list(VM *vm, Value *args, int argc, int i, const char *fn, List **out) {
  if (i >= argc || !is_obj(args[i], OBJ_LIST)) return bad(vm, fn, i, "List");
  *out = (List *)args[i].o;
  return 1;
}
int pw_arg_map(VM *vm, Value *args, int argc, int i, const char *fn, Map **out) {
  if (i >= argc || !is_obj(args[i], OBJ_MAP)) return bad(vm, fn, i, "Map");
  *out = (Map *)args[i].o;
  return 1;
}

Value pw_text(VM *vm, const char *s, size_t n) {
  return val_obj(str_new(vm, s, (int)n));
}

void pw_map_set(VM *vm, Map *m, const char *key, Value value) {
  vm_push(vm, value);
  Value k = pw_text(vm, key, strlen(key));
  vm_push(vm, k);
  map_set(vm, m, k, value);
  vm_pop(vm);
  vm_pop(vm);
}

int pw_utf8_valid(const unsigned char *s, size_t n) {
  size_t i = 0;
  while (i < n) {
    unsigned char c = s[i];
    if (c < 0x80) { i++; continue; }
    size_t need;
    uint32_t cp, min;
    if (c >= 0xC2 && c <= 0xDF) { need = 1; cp = c & 0x1Fu; min = 0x80; }
    else if ((c & 0xF0) == 0xE0) { need = 2; cp = c & 0x0Fu; min = 0x800; }
    else if (c >= 0xF0 && c <= 0xF4) { need = 3; cp = c & 0x07u; min = 0x10000; }
    else return 0;
    if (n - i <= need) return 0;
    for (size_t k = 1; k <= need; k++) {
      if ((s[i + k] & 0xC0) != 0x80) return 0;
      cp = (cp << 6) | (s[i + k] & 0x3Fu);
    }
    if (cp < min || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) return 0;
    i += need + 1;
  }
  return 1;
}

/* pw_url_decode(text, plus_is_space) -> Text; raises on bad escapes/UTF-8 */
static Value n_url_decode(VM *vm, Value *args, int argc) {
  Str *s;
  if (!pw_arg_text(vm, args, argc, 0, "pw_url_decode", &s)) return val_nil();
  int plus = argc > 1 && args[1].tag == VAL_BOOL && args[1].b;
  char *t = por_alloc((size_t)s->len + 1);
  size_t n = 0;
  int ok = 1;
  for (int i = 0; i < s->len && ok; i++) {
    char ch = s->bytes[i];
    if (ch == '+' && plus) ch = ' ';
    else if (ch == '%') {
      ok = i + 2 < s->len && isxdigit((unsigned char)s->bytes[i + 1]) && isxdigit((unsigned char)s->bytes[i + 2]);
      if (ok) {
        char h[3] = {s->bytes[i + 1], s->bytes[i + 2], 0};
        ch = (char)strtol(h, NULL, 16);
        i += 2;
        ok = ch != 0;
      }
    }
    if (ok) t[n++] = ch;
  }
  ok = ok && pw_utf8_valid((unsigned char *)t, n);
  Value v = ok ? pw_text(vm, t, n) : val_nil();
  free(t);
  if (!ok) vm_raise_msg(vm, "input", "invalid URL encoding");
  return v;
}

static const NativeEntry COMMON[] = {
  {"pw_url_decode", n_url_decode, 2},
  {NULL, NULL, 0}
};
const NativeEntry *pw_common_find(const char *name) {
  for (int i = 0; COMMON[i].name; i++)
    if (strcmp(COMMON[i].name, name) == 0) return &COMMON[i];
  return NULL;
}
