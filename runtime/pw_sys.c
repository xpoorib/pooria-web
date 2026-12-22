/* Process, filesystem and environment primitives for the POORIA Web CLI,
 * development server and static file handling. */
#define _GNU_SOURCE
#define _DEFAULT_SOURCE
#define _DARWIN_C_SOURCE
#include "pw_native.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

#ifndef PW_VERSION
#define PW_VERSION "dev"
#endif

/* Upstream json.c builds its output in a tmpfile(). A real file per JSON
 * response is slow and needs a writable /tmp, so Linux gets a memory file. */
FILE *pw_tmpfile(void);
FILE *pw_tmpfile(void) {
#ifdef __linux__
  int fd = memfd_create("pooria-web-json", MFD_CLOEXEC);
  if (fd >= 0) {
    FILE *f = fdopen(fd, "w+b");
    if (f) return f;
    close(fd);
  }
#endif
  return tmpfile();
}

static int g_argc;
static char **g_argv;
void pw_set_args(int argc, char **argv) { g_argc = argc; g_argv = argv; }

static Value n_args(VM *vm, Value *args, int argc) {
  (void)args; (void)argc;
  List *l = list_new(vm, g_argc);
  vm_push(vm, val_obj(l));
  for (int i = 1; i < g_argc; i++) {
    Value v = pw_text(vm, g_argv[i], strlen(g_argv[i]));
    vm_push(vm, v);
    list_push_value(vm, l, v);
    vm_pop(vm);
  }
  return vm_pop(vm);
}

static Value n_version(VM *vm, Value *args, int argc) {
  (void)args; (void)argc;
  return pw_text(vm, PW_VERSION, strlen(PW_VERSION));
}

static Value n_exe(VM *vm, Value *args, int argc) {
  (void)args; (void)argc;
  char raw[PATH_MAX], real[PATH_MAX];
#ifdef __APPLE__
  uint32_t n = sizeof raw;
  if (_NSGetExecutablePath(raw, &n) != 0) raw[0] = 0;
#else
  ssize_t n = readlink("/proc/self/exe", raw, sizeof raw - 1);
  raw[n < 0 ? 0 : n] = 0;
#endif
  if (!realpath(raw, real)) { vm_raise_msg(vm, "io", "cannot locate the running executable"); return val_nil(); }
  return pw_text(vm, real, strlen(real));
}

static int build_argv(VM *vm, List *av, char **cargv, const char *fn) {
  if (av->len < 1 || av->len > 60) { vm_raise_msg(vm, "fault", "%s: 1..60 arguments required", fn); return 0; }
  for (int i = 0; i < av->len; i++) {
    if (!is_obj(av->items[i], OBJ_STR)) { vm_raise_msg(vm, "fault", "%s: arguments must be Text", fn); return 0; }
    cargv[i] = ((Str *)av->items[i].o)->bytes;
  }
  cargv[av->len] = NULL;
  return 1;
}
static void apply_env(Map *env) {
  for (int i = 0; i < env->cap; i++)
    if (env->state[i] == 1 && is_obj(env->keys[i], OBJ_STR) && is_obj(env->vals[i], OBJ_STR))
      setenv(((Str *)env->keys[i].o)->bytes, ((Str *)env->vals[i].o)->bytes, 1);
}

/* pw_spawn(argv, env, keep_fd, output) -> pid. No shell is involved. keep_fd
 * (>= 3) is inherited by the child; everything else is close-on-exec. With a
 * non-empty `output` the child's stdout and stderr go to that file. */
static Value n_spawn(VM *vm, Value *args, int argc) {
  List *av;
  Map *env;
  int64_t keep;
  Str *output;
  char *cargv[64];
  if (!pw_arg_list(vm, args, argc, 0, "pw_spawn", &av) || !pw_arg_map(vm, args, argc, 1, "pw_spawn", &env) ||
      !pw_arg_int(vm, args, argc, 2, "pw_spawn", &keep) || !pw_arg_cstr(vm, args, argc, 3, "pw_spawn", &output) ||
      !build_argv(vm, av, cargv, "pw_spawn")) return val_nil();
  fflush(stdout);
  pid_t pid = fork();
  if (pid < 0) { vm_raise_msg(vm, "io", "fork failed: %s", strerror(errno)); return val_nil(); }
  if (pid == 0) {
    signal(SIGINT, SIG_DFL);
    signal(SIGTERM, SIG_DFL);
    if (output->len > 0) {
      int fd = open(output->bytes, O_WRONLY | O_CREAT | O_TRUNC, 0600);
      if (fd < 0 || dup2(fd, 1) < 0 || dup2(fd, 2) < 0) _exit(126);
    }
    if (keep >= 3) fcntl((int)keep, F_SETFD, 0);
    apply_env(env);
    execv(cargv[0], cargv);
    fprintf(stderr, "cannot execute %s: %s\n", cargv[0], strerror(errno));
    _exit(127);
  }
  return val_int(pid);
}

/* pw_exec(argv, env, dir): become another program, started in `dir` */
static Value n_exec(VM *vm, Value *args, int argc) {
  List *av;
  Map *env;
  Str *dir;
  char *cargv[64];
  if (!pw_arg_list(vm, args, argc, 0, "pw_exec", &av) || !pw_arg_map(vm, args, argc, 1, "pw_exec", &env) ||
      !pw_arg_cstr(vm, args, argc, 2, "pw_exec", &dir) || !build_argv(vm, av, cargv, "pw_exec")) return val_nil();
  fflush(stdout);
  if (chdir(dir->bytes) != 0) { vm_raise_msg(vm, "io", "cannot enter '%s': %s", dir->bytes, strerror(errno)); return val_nil(); }
  apply_env(env);
  execv(cargv[0], cargv);
  vm_raise_msg(vm, "io", "cannot execute %s: %s", cargv[0], strerror(errno));
  return val_nil();
}

/* pw_wait(pid, block) -> exit code (128+signal when killed), nil if running */
static Value n_wait(VM *vm, Value *args, int argc) {
  int64_t pid;
  if (!pw_arg_int(vm, args, argc, 0, "pw_wait", &pid)) return val_nil();
  int block = argc > 1 && args[1].tag == VAL_BOOL && args[1].b, st = 0;
  pid_t r;
  do r = waitpid((pid_t)pid, &st, block ? 0 : WNOHANG); while (r < 0 && errno == EINTR);
  if (r == 0) return val_nil();
  if (r < 0) return val_int(-1);
  return val_int(WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st));
}

static Value n_kill(VM *vm, Value *args, int argc) {
  int64_t pid;
  if (!pw_arg_int(vm, args, argc, 0, "pw_kill", &pid)) return val_nil();
  if (pid <= 1) { vm_raise_msg(vm, "fault", "pw_kill: invalid pid"); return val_nil(); }
  return val_bool(kill((pid_t)pid, argc > 1 && args[1].tag == VAL_BOOL && args[1].b ? SIGKILL : SIGTERM) == 0);
}

/* The dev supervisor needs Ctrl-C to become a flag it can poll. */
static volatile sig_atomic_t g_stop;
static void stop_handler(int s) { (void)s; g_stop = 1; }
static Value n_catch_stop(VM *vm, Value *args, int argc) {
  (void)vm; (void)args; (void)argc;
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = stop_handler;
  sigaction(SIGINT, &sa, NULL);
  sigaction(SIGTERM, &sa, NULL);
  return val_nil();
}
static Value n_stop_requested(VM *vm, Value *args, int argc) {
  (void)vm; (void)args; (void)argc;
  return val_bool(g_stop);
}

static int64_t mtime_ns(const struct stat *st) {
#ifdef __APPLE__
  return (int64_t)st->st_mtimespec.tv_sec * 1000000000 + st->st_mtimespec.tv_nsec;
#else
  return (int64_t)st->st_mtim.tv_sec * 1000000000 + st->st_mtim.tv_nsec;
#endif
}

static uint64_t mix(uint64_t h, const void *p, size_t n) {
  const unsigned char *b = p;
  while (n--) h = (h ^ *b++) * 1099511628211ull;
  return h;
}
/* Order-independent change detector over names, sizes and nanosecond mtimes. */
static uint64_t walk(const char *path, const char *suffix, int depth) {
  struct stat st;
  if (depth > 32 || lstat(path, &st) != 0 || S_ISLNK(st.st_mode)) return 0;
  if (S_ISREG(st.st_mode)) {
    size_t n = strlen(path), m = strlen(suffix);
    if (m && (n < m || strcmp(path + n - m, suffix) != 0)) return 0;
    int64_t meta[2] = {mtime_ns(&st), (int64_t)st.st_size};
    return mix(mix(14695981039346656037ull, path, n), meta, sizeof meta);
  }
  if (!S_ISDIR(st.st_mode)) return 0;
  DIR *d = opendir(path);
  if (!d) return 0;
  uint64_t sum = 0;
  struct dirent *e;
  while ((e = readdir(d))) {
    if (e->d_name[0] == '.' || !strcmp(e->d_name, "node_modules") || !strcmp(e->d_name, "dist")) continue;
    char child[PATH_MAX];
    if (snprintf(child, sizeof child, "%s/%s", path, e->d_name) < (int)sizeof child)
      sum += walk(child, suffix, depth + 1);
  }
  closedir(d);
  return sum;
}

/* pw_fingerprint(paths, suffix) -> Text that changes when any file changes */
static Value n_fingerprint(VM *vm, Value *args, int argc) {
  List *paths;
  Str *suffix;
  if (!pw_arg_list(vm, args, argc, 0, "pw_fingerprint", &paths) ||
      !pw_arg_cstr(vm, args, argc, 1, "pw_fingerprint", &suffix)) return val_nil();
  uint64_t sum = 0;
  for (int i = 0; i < paths->len; i++)
    if (is_obj(paths->items[i], OBJ_STR)) sum += walk(((Str *)paths->items[i].o)->bytes, suffix->bytes, 0);
  char t[24];
  int n = snprintf(t, sizeof t, "%016llx", (unsigned long long)sum);
  return pw_text(vm, t, (size_t)n);
}

static Value n_fingerprint_delta(VM *vm, Value *args, int argc) {
  Str *a, *b;
  if (!pw_arg_cstr(vm, args, argc, 0, "pw_fingerprint_delta", &a) ||
      !pw_arg_cstr(vm, args, argc, 1, "pw_fingerprint_delta", &b)) return val_nil();
  char t[24];
  int n = snprintf(t, sizeof t, "%016llx",
                   strtoull(b->bytes, NULL, 16) - strtoull(a->bytes, NULL, 16));
  return pw_text(vm, t, (size_t)n);
}

/* pw_locate(root, relative) -> {path, size, etag} or nil. Both paths are
 * resolved with realpath, so neither ".." nor a symlink can leave root. */
static Value n_locate(VM *vm, Value *args, int argc) {
  Str *root, *rel;
  if (!pw_arg_cstr(vm, args, argc, 0, "pw_locate", &root) ||
      !pw_arg_cstr(vm, args, argc, 1, "pw_locate", &rel)) return val_nil();
  char base[PATH_MAX], joined[PATH_MAX], full[PATH_MAX];
  struct stat st;
  if (!realpath(root->bytes, base) ||
      snprintf(joined, sizeof joined, "%s/%s", base, rel->bytes) >= (int)sizeof joined ||
      !realpath(joined, full)) return val_nil();
  size_t n = strlen(base);
  if (strncmp(full, base, n) != 0 || (full[n] != '/' && n > 1)) return val_nil();
  if (stat(full, &st) != 0 || !S_ISREG(st.st_mode)) return val_nil();
  char etag[64];
  int en = snprintf(etag, sizeof etag, "\"%llx-%llx\"", (unsigned long long)mtime_ns(&st),
                    (unsigned long long)st.st_size);
  Map *m = map_new(vm, 4);
  vm_push(vm, val_obj(m));
  pw_map_set(vm, m, "path", pw_text(vm, full, strlen(full)));
  pw_map_set(vm, m, "size", val_int(st.st_size));
  pw_map_set(vm, m, "etag", pw_text(vm, etag, (size_t)en));
  return vm_pop(vm);
}

static Value n_mkdirs(VM *vm, Value *args, int argc) {
  Str *p;
  if (!pw_arg_cstr(vm, args, argc, 0, "pw_mkdirs", &p)) return val_nil();
  char t[PATH_MAX];
  if (snprintf(t, sizeof t, "%s", p->bytes) >= (int)sizeof t) { vm_raise_msg(vm, "io", "path too long"); return val_nil(); }
  for (char *s = t + 1; *s; s++)
    if (*s == '/') { *s = 0; mkdir(t, 0755); *s = '/'; }
  mkdir(t, 0755);
  struct stat st;
  if (stat(t, &st) != 0 || !S_ISDIR(st.st_mode)) vm_raise_msg(vm, "io", "cannot create directory '%s'", t);
  return val_nil();
}

/* pw_make_executable(path): used for the runtime copied into a build */
static Value n_make_executable(VM *vm, Value *args, int argc) {
  Str *p;
  if (!pw_arg_cstr(vm, args, argc, 0, "pw_make_executable", &p)) return val_nil();
  if (chmod(p->bytes, 0755) != 0) vm_raise_msg(vm, "io", "cannot chmod '%s'", p->bytes);
  return val_nil();
}

/* pw_utc(epoch_ms) -> "YYYY-MM-DDTHH:MM:SSZ" */
static Value n_utc(VM *vm, Value *args, int argc) {
  int64_t ms;
  if (!pw_arg_int(vm, args, argc, 0, "pw_utc", &ms)) return val_nil();
  time_t t = (time_t)(ms / 1000);
  struct tm tm;
  char out[40];
  if (!gmtime_r(&t, &tm)) { vm_raise_msg(vm, "fault", "pw_utc: time out of range"); return val_nil(); }
  size_t n = strftime(out, sizeof out, "%Y-%m-%dT%H:%M:%SZ", &tm);
  return pw_text(vm, out, n);
}

/* browser/pw_browser.c implements this against the real page. Elsewhere it
 * fails loudly instead of pretending to be a browser. */
static Value n_browser_only(VM *vm, Value *args, int argc) {
  (void)args; (void)argc;
  vm_raise_msg(vm, "browser", "the Browser module only works in a client program running in a web browser");
  return val_nil();
}

static const NativeEntry TABLE[] = {
  {"pw_args", n_args, 0},
  {"pw_version", n_version, 0},
  {"pw_exe", n_exe, 0},
  {"pw_spawn", n_spawn, 4},
  {"pw_exec", n_exec, 3},
  {"pw_wait", n_wait, 2},
  {"pw_kill", n_kill, 2},
  {"pw_catch_stop", n_catch_stop, 0},
  {"pw_stop_requested", n_stop_requested, 0},
  {"pw_fingerprint", n_fingerprint, 2},
  {"pw_fingerprint_delta", n_fingerprint_delta, 2},
  {"pw_locate", n_locate, 2},
  {"pw_mkdirs", n_mkdirs, 1},
  {"pw_make_executable", n_make_executable, 1},
  {"pw_utc", n_utc, 1},
  {"pw_host", n_browser_only, 2},
  {NULL, NULL, 0}
};

const NativeEntry *pw_sys_find(const char *name) {
  for (int i = 0; TABLE[i].name; i++)
    if (strcmp(TABLE[i].name, name) == 0) return &TABLE[i];
  return NULL;
}
