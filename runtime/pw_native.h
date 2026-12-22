#ifndef PW_NATIVE_H
#define PW_NATIVE_H
/* POORIA Web host primitives.
 *
 * Everything the framework can express in POORIA is written in POORIA
 * (see framework/). C is used only where the language has no primitive:
 * a poll(2) event loop that keeps raw bytes out of Text, cryptography,
 * process control for the dev server, and the SQL engine binding.
 */
#include "common.h"
#include "vm.h"

const NativeEntry *pw_http_find(const char *name);
const NativeEntry *pw_crypto_find(const char *name);
const NativeEntry *pw_sys_find(const char *name);
const NativeEntry *pw_common_find(const char *name);
extern const NativeEntry pw_as_entry;
/* from pooria-framework/runtime/pf_pooriadb.c (used unmodified) */
const NativeEntry *pf_pooriadb_find(const char *name);
/* upstream natives.c compiled with -Dnative_find=por_core_native_find */
const NativeEntry *por_core_native_find(const char *name);

/* ---- argument helpers (raise a catchable fault and return 0) ---------- */
int pw_arg_text(VM *vm, Value *args, int argc, int i, const char *fn, Str **out);
int pw_arg_int(VM *vm, Value *args, int argc, int i, const char *fn, int64_t *out);
int pw_arg_list(VM *vm, Value *args, int argc, int i, const char *fn, List **out);
int pw_arg_map(VM *vm, Value *args, int argc, int i, const char *fn, Map **out);
/* Text without NUL bytes, usable as a C string (paths, header values). */
int pw_arg_cstr(VM *vm, Value *args, int argc, int i, const char *fn, Str **out);

/* map[key] = value; `value` may be freshly allocated and unrooted. */
void pw_map_set(VM *vm, Map *m, const char *key, Value value);
Value pw_text(VM *vm, const char *s, size_t n);

/* ---- shared utilities -------------------------------------------------- */
int pw_utf8_valid(const unsigned char *s, size_t n);
int pw_random(unsigned char *buf, size_t n); /* 1 on success */
void pw_sha256(const void *data, size_t n, unsigned char out[32]);
void pw_sha1(const void *data, size_t n, unsigned char out[20]);
size_t pw_base64(const unsigned char *in, size_t n, char *out); /* NUL-terminated */
int64_t pw_mono_ms(void);

void pw_set_args(int argc, char **argv);

#endif
