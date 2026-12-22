/* A web page has no filesystem, sockets or curl. These satisfy the linker for
 * the upstream natives and report failure, so Files, Net and HTTP calls raise
 * an ordinary POORIA error in a client program. Use the Browser module. */
#include "common.h"
#include "fs.h"
#include "http.h"
#include "net.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>

#define NO "not available in the browser"
static int no(char *err, size_t n) { if (err && n) snprintf(err, n, NO); errno = ENOSYS; return -1; }
static int noa(char **err) { if (err) *err = por_strdup(NO); errno = ENOSYS; return -1; }

int fs_exists(const char *p) { (void)p; return 0; }
int fs_is_symlink(const char *p) { (void)p; return 0; }
long fs_file_size(const char *p) { (void)p; return -1; }
long long fs_mtime(const char *p) { (void)p; return -1; }
int fs_rename(const char *a, const char *b) { (void)a; (void)b; return -1; }
int fs_rm_rf(const char *p) { (void)p; return -1; }
int fs_copy(const char *a, const char *b, char **err) { (void)a; (void)b; return noa(err); }
int fs_rmdir(const char *p, char **err) { (void)p; return noa(err); }
char *fs_temp_file(void) { return NULL; }
char *fs_temp_dir(void) { return NULL; }
char *fs_cwd(void) { return NULL; }
int fs_lock(const char *p, int t) { (void)p; (void)t; return -1; }
int fs_unlock(const char *p) { (void)p; return -1; }
char *fs_normalize(const char *p) { return por_strdup(p); }
char *fs_join(const char *a, const char *b) {
  size_t n = strlen(a), m = strlen(b);
  char *out = por_alloc(n + m + 2);
  memcpy(out, a, n);
  out[n] = '/';
  memcpy(out + n + 1, b, m + 1);
  return out;
}

int por_tcp_listen(const char *h, int p, int b, char *e, size_t n) { (void)h; (void)p; (void)b; return no(e, n); }
int por_tcp_connect(const char *h, int p, int t, char *e, size_t n) { (void)h; (void)p; (void)t; return no(e, n); }
int por_tcp_accept(int h, int t, char *e, size_t n) { (void)h; (void)t; return no(e, n); }
long por_tcp_send(int h, const char *d, size_t l, char *e, size_t n) { (void)h; (void)d; (void)l; return no(e, n); }
char *por_tcp_recv(int h, size_t m, int t, size_t *l, char *e, size_t n) {
  (void)h; (void)m; (void)t;
  if (l) *l = 0;
  no(e, n);
  return NULL;
}
int por_tcp_close(int h, char *e, size_t n) { (void)h; return no(e, n); }
int por_tcp_set_timeout(int h, int t, char *e, size_t n) { (void)h; (void)t; return no(e, n); }
int por_tcp_local_port(int h, char *e, size_t n) { (void)h; return no(e, n); }

int http_request_mem(const char *method, const char *url, const char *const *headers, int nheaders,
                     const char *body, size_t body_len, const HttpOpts *opts, int *out_status,
                     char **out_hdrs, uint8_t **out, size_t *out_len, char *err, size_t errsz) {
  (void)method; (void)url; (void)headers; (void)nheaders; (void)body; (void)body_len; (void)opts;
  if (out_status) *out_status = 0;
  if (out_hdrs) *out_hdrs = NULL;
  if (out) *out = NULL;
  if (out_len) *out_len = 0;
  return no(err, errsz);
}
