/* HTTP/1.1 + WebSocket transport for POORIA Web.
 *
 * One poll(2) loop, one thread. pw_poll() performs socket I/O until there is
 * something for the application to do and returns it as a Map: a complete
 * request, a WebSocket message or close, or a shutdown notice. Request bodies
 * stay in this file as raw bytes; POORIA code sees only validated UTF-8 Text
 * plus explicit accessors for multipart parts.
 *
 * Policy (routing, cookies, sessions, CSRF, origin checks) lives in POORIA.
 * Framing, size limits and deadlines live here, where they cannot be skipped.
 */
#define _GNU_SOURCE
#define _DEFAULT_SOURCE
#define _DARWIN_C_SOURCE
#include "pw_native.h"
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define MAX_CONNS 512
#define MAX_HEADERS 100
#define WS_OUT_LIMIT (1024u * 1024u) /* slow consumers are dropped */
#define WS_PING_MS 25000
#define WS_DEAD_MS 70000
#define DRAIN_MS 1500

typedef enum { C_FREE = 0, C_READ, C_APP, C_WRITE, C_DRAIN, C_WS, C_WS_BYE } State;

typedef struct { char *p; size_t len, cap; } Bytes;

typedef struct {
  int fd;
  State state;
  int gen;
  char remote[64];
  int64_t deadline, last_in, last_ping;

  Bytes in;
  size_t scanned;          /* header terminator search resume point */
  size_t head_len, body_len;
  int parsed;              /* header block accepted */
  int is_head, keep, drain_after, continued;
  int upgrade;             /* a valid WebSocket handshake was requested */
  char ws_key[32];
  char boundary[72];       /* multipart boundary, "" when not multipart */
  int boundary_ok;         /* boundary extracted and usable ("?" alone is valid) */

  Bytes out;
  size_t out_off;
  int file_fd;
  int64_t file_left;

  Bytes msg;               /* reassembled WebSocket message */
  int msg_open;
  int close_code;          /* close event to report, 0 = none pending */
} Conn;

static struct {
  int fd, open, stopping, told;
  int64_t max_header, max_body, max_message;
  int64_t request_ms, idle_ms;
  int cursor, next_gen, current; /* current: index awaiting pw_respond */
  Conn conns[MAX_CONNS];
} S = {.fd = -1, .current = -1};

static volatile sig_atomic_t got_signal;
static void on_signal(int sig) {
  if (got_signal) _exit(128 + sig); /* second Ctrl-C: stop now */
  got_signal = sig;
}

int64_t pw_mono_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

/* ---- byte buffers ------------------------------------------------------- */

static void bytes_put(Bytes *b, const void *p, size_t n) {
  if (!n) return;
  if (b->len + n > b->cap) {
    size_t cap = b->cap ? b->cap : 1024;
    while (cap < b->len + n) cap *= 2;
    b->p = por_realloc(b->p, cap);
    b->cap = cap;
  }
  memcpy(b->p + b->len, p, n);
  b->len += n;
}
static void bytes_puts(Bytes *b, const char *s) { bytes_put(b, s, strlen(s)); }
static void bytes_drop(Bytes *b, size_t n) {
  if (n < b->len) memmove(b->p, b->p + n, b->len - n);
  b->len -= n;
}
static void bytes_free(Bytes *b) { free(b->p); memset(b, 0, sizeof *b); }

/* ---- connections -------------------------------------------------------- */

static int64_t conn_id(const Conn *c) {
  return ((int64_t)c->gen << 10) | (int64_t)(c - S.conns);
}
static Conn *conn_find(int64_t id) {
  int i = (int)(id & 1023);
  if (id <= 0 || i >= MAX_CONNS) return NULL;
  Conn *c = &S.conns[i];
  return c->state != C_FREE && conn_id(c) == id ? c : NULL;
}
static void set_nonblock(int fd) {
  fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);
  fcntl(fd, F_SETFD, FD_CLOEXEC);
}
static void conn_close(Conn *c) {
  if (c->fd >= 0) close(c->fd);
  if (c->file_fd >= 0) close(c->file_fd);
  bytes_free(&c->in);
  bytes_free(&c->out);
  bytes_free(&c->msg);
  if (S.current == (int)(c - S.conns)) S.current = -1;
  c->state = C_FREE;
  c->fd = c->file_fd = -1;
}
/* A WebSocket that ended must be reported to the application exactly once. */
static void ws_gone(Conn *c, int code) {
  if (c->state != C_WS) return;
  if (c->fd >= 0) { close(c->fd); c->fd = -1; }
  c->close_code = code;
  c->state = C_WS_BYE;
}

static void conn_accept(void) {
  for (;;) {
    struct sockaddr_storage ss;
    socklen_t sl = sizeof ss;
    int fd = accept(S.fd, (struct sockaddr *)&ss, &sl);
    if (fd < 0) return;
    Conn *c = NULL;
    for (int i = 0; i < MAX_CONNS && !c; i++)
      if (S.conns[i].state == C_FREE) c = &S.conns[i];
    if (!c) {
      static const char busy[] = "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\n"
                                 "Retry-After: 1\r\nConnection: close\r\n\r\n";
      ssize_t ignored = send(fd, busy, sizeof busy - 1, MSG_DONTWAIT);
      (void)ignored;
      close(fd);
      continue;
    }
    memset(c, 0, sizeof *c);
    c->fd = fd;
    c->file_fd = -1;
    c->state = C_READ;
    S.next_gen = S.next_gen >= 0x7ffffff0 ? 1 : S.next_gen + 1;
    c->gen = S.next_gen;
    c->deadline = pw_mono_ms() + S.request_ms;
    set_nonblock(fd);
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
    if (getnameinfo((struct sockaddr *)&ss, sl, c->remote, sizeof c->remote, NULL, 0,
                    NI_NUMERICHOST) != 0) strcpy(c->remote, "unknown");
  }
}

/* ---- responses ----------------------------------------------------------- */

static const char *reason(int s) {
  switch (s) {
    case 101: return "Switching Protocols"; case 200: return "OK";
    case 201: return "Created"; case 202: return "Accepted"; case 204: return "No Content";
    case 301: return "Moved Permanently"; case 302: return "Found"; case 303: return "See Other";
    case 304: return "Not Modified"; case 307: return "Temporary Redirect";
    case 308: return "Permanent Redirect"; case 400: return "Bad Request";
    case 401: return "Unauthorized"; case 403: return "Forbidden"; case 404: return "Not Found";
    case 405: return "Method Not Allowed"; case 406: return "Not Acceptable";
    case 408: return "Request Timeout"; case 409: return "Conflict"; case 410: return "Gone";
    case 413: return "Content Too Large"; case 415: return "Unsupported Media Type";
    case 422: return "Unprocessable Content"; case 426: return "Upgrade Required";
    case 429: return "Too Many Requests"; case 431: return "Request Header Fields Too Large";
    case 500: return "Internal Server Error"; case 501: return "Not Implemented";
    case 503: return "Service Unavailable"; case 505: return "HTTP Version Not Supported";
    default: return "Status";
  }
}

static void put_date(Bytes *b) {
  char d[64];
  time_t now = time(NULL);
  struct tm tm;
  gmtime_r(&now, &tm);
  size_t n = strftime(d, sizeof d, "Date: %a, %d %b %Y %H:%M:%S GMT\r\n", &tm);
  bytes_put(b, d, n);
}

static void begin_response(Conn *c, int status) {
  char line[96];
  int n = snprintf(line, sizeof line, "HTTP/1.1 %d %s\r\n", status, reason(status));
  c->out.len = 0;
  c->out_off = 0;
  bytes_put(&c->out, line, (size_t)n);
  put_date(&c->out);
}

static void start_writing(Conn *c) {
  c->state = C_WRITE;
  c->deadline = pw_mono_ms() + S.request_ms;
  if (S.current == (int)(c - S.conns)) S.current = -1;
}

/* Transport-level failure: answer without involving the application. */
static void reject(Conn *c, int status) {
  char tail[256];
  begin_response(c, status);
  int n = snprintf(tail, sizeof tail,
                   "Content-Type: text/plain; charset=utf-8\r\nX-Content-Type-Options: nosniff\r\nContent-Length: %zu\r\n"
                   "Connection: close\r\n\r\n%s", strlen(reason(status)), reason(status));
  bytes_put(&c->out, tail, (size_t)n);
  c->keep = 0;
  c->drain_after = 1; /* let the client read the answer before a reset */
  start_writing(c);
}

/* ---- request parsing ------------------------------------------------------ */

static int is_token(unsigned char ch) {
  return isalnum(ch) || (ch && strchr("!#$%&'*+-.^_`|~", ch) != NULL);
}

typedef struct { const char *name, *value; size_t nname, nvalue; } Hdr;
static Hdr hdrs[MAX_HEADERS];
static int n_hdrs;
static const char *req_method, *req_target;
static size_t n_method, n_target;
static int req_minor;

static int hdr_is(const Hdr *h, const char *name) {
  return h->nname == strlen(name) && strncasecmp(h->name, name, h->nname) == 0;
}
static const Hdr *hdr_get(const char *name) {
  for (int i = 0; i < n_hdrs; i++) if (hdr_is(&hdrs[i], name)) return &hdrs[i];
  return NULL;
}
static int hdr_has_word(const Hdr *h, const char *word) {
  size_t w = strlen(word);
  if (!h) return 0;
  for (size_t i = 0; i < h->nvalue;) {
    while (i < h->nvalue && (h->value[i] == ' ' || h->value[i] == ',' || h->value[i] == '\t')) i++;
    size_t s = i;
    while (i < h->nvalue && h->value[i] != ',') i++;
    size_t e = i;
    while (e > s && (h->value[e - 1] == ' ' || h->value[e - 1] == '\t')) e--;
    if (e - s == w && strncasecmp(h->value + s, word, w) == 0) return 1;
  }
  return 0;
}

/* Parse the header block p[0..n) (terminated by CRLFCRLF). Returns 0 or the
 * HTTP status to reject with. Strict on purpose: anything two parsers could
 * read differently (bare LF, folded headers, spaces before ':', duplicate
 * framing headers) is an error, which closes request-smuggling tricks. */
static int parse_head(const char *p, size_t n) {
  const char *end = p + n - 2; /* the blank line's CRLF */
  const char *eol = memmem(p, n, "\r\n", 2);
  const char *s = p;
  n_hdrs = 0;
  while (s < eol && is_token((unsigned char)*s)) s++;
  req_method = p;
  n_method = (size_t)(s - p);
  if (n_method < 1 || n_method > 16 || s >= eol || *s != ' ') return 400;
  req_target = ++s;
  while (s < eol && *s != ' ') {
    if ((unsigned char)*s <= 0x20 || (unsigned char)*s >= 0x7f) return 400;
    s++;
  }
  n_target = (size_t)(s - req_target);
  if (n_target < 1 || eol - s != 9 || memcmp(s, " HTTP/1.", 8) != 0) {
    if (eol - s >= 6 && memcmp(s, " HTTP/", 6) == 0) return 505;
    return 400;
  }
  if (s[8] != '0' && s[8] != '1') return 505;
  req_minor = s[8] - '0';
  if (*req_target != '/' && !(n_target == 1 && *req_target == '*')) return 400;

  for (p = eol + 2; p < end; p = eol + 2) {
    eol = memmem(p, (size_t)(end - p) + 2, "\r\n", 2);
    if (n_hdrs >= MAX_HEADERS) return 431;
    Hdr *h = &hdrs[n_hdrs++];
    s = p;
    while (s < eol && is_token((unsigned char)*s)) s++;
    if (s == p || s >= eol || *s != ':') return 400;
    h->name = p;
    h->nname = (size_t)(s - p);
    s++;
    const char *e = eol;
    while (s < e && (*s == ' ' || *s == '\t')) s++;
    while (e > s && (e[-1] == ' ' || e[-1] == '\t')) e--;
    for (const char *q = s; q < e; q++)
      if (((unsigned char)*q < 0x20 && *q != '\t') || *q == 0x7f) return 400;
    h->value = s;
    h->nvalue = (size_t)(e - s);
  }
  return 0;
}

static void find_boundary(Conn *c, const Hdr *ct) {
  c->boundary[0] = 0;
  c->boundary_ok = 0;
  static const char want[] = "multipart/form-data";
  if (!ct || ct->nvalue < sizeof want - 1 || strncasecmp(ct->value, want, sizeof want - 1)) return;
  strcpy(c->boundary, "?"); /* multipart, but unusable unless replaced below */
  const char *p = ct->value + sizeof want - 1, *end = ct->value + ct->nvalue;
  while (p < end) {
    while (p < end && (*p == ';' || *p == ' ' || *p == '\t')) p++;
    const char *key = p;
    while (p < end && *p != '=' && *p != ';') p++;
    int match = p - key == 8 && strncasecmp(key, "boundary", 8) == 0 && p < end && *p == '=';
    if (p < end && *p == '=') p++;
    int quoted = p < end && *p == '"';
    if (quoted) p++;
    const char *v = p;
    while (p < end && (quoted ? *p != '"' : (*p != ';' && *p != ' '))) p++;
    if (match) {
      size_t len = (size_t)(p - v);
      if (len >= 1 && len <= 70) { memcpy(c->boundary, v, len); c->boundary[len] = 0; c->boundary_ok = 1; }
      return;
    }
    if (quoted && p < end) p++;
  }
}

/* Returns 1 when a full request is buffered, 0 when more input is needed. */
static int request_ready(Conn *c) {
  if (!c->parsed) {
    while (c->in.len >= 2 && c->in.p[0] == '\r' && c->in.p[1] == '\n' && !c->scanned)
      bytes_drop(&c->in, 2); /* RFC 9112 2.2: ignore leading empty lines */
    size_t from = c->scanned > 3 ? c->scanned - 3 : 0;
    char *hit = c->in.len > from
      ? memmem(c->in.p + from, c->in.len - from, "\r\n\r\n", 4) : NULL;
    c->scanned = c->in.len;
    if (!hit) {
      if ((int64_t)c->in.len > S.max_header) reject(c, 431);
      return 0;
    }
    c->head_len = (size_t)(hit - c->in.p) + 4;
    if ((int64_t)c->head_len > S.max_header) { reject(c, 431); return 0; }
    int bad = parse_head(c->in.p, c->head_len);
    if (bad) { reject(c, bad); return 0; }
    int hosts = 0, lengths = 0;
    const Hdr *cl = NULL;
    for (int i = 0; i < n_hdrs; i++) {
      if (hdr_is(&hdrs[i], "host")) hosts++;
      else if (hdr_is(&hdrs[i], "content-length")) { lengths++; cl = &hdrs[i]; }
      else if (hdr_is(&hdrs[i], "transfer-encoding")) { reject(c, 501); return 0; }
    }
    if (hosts > 1 || lengths > 1 || (req_minor == 1 && hosts == 0)) { reject(c, 400); return 0; }
    c->body_len = 0;
    if (cl) {
      if (cl->nvalue < 1) { reject(c, 400); return 0; }
      uint64_t v = 0;
      for (size_t i = 0; i < cl->nvalue; i++) {
        if (cl->value[i] < '0' || cl->value[i] > '9') { reject(c, 400); return 0; }
        uint64_t d = (uint64_t)(cl->value[i] - '0');
        if (v > (UINT64_MAX - d) / 10) v = UINT64_MAX; /* saturate: still above max_body, so 413 */
        else v = v * 10 + d;
      }
      if (v > (uint64_t)S.max_body) { reject(c, 413); return 0; }
      c->body_len = (size_t)v;
    }
    const Hdr *conn = hdr_get("connection");
    c->keep = !S.stopping && !hdr_has_word(conn, "close") &&
              (req_minor == 1 || hdr_has_word(conn, "keep-alive"));
    c->is_head = n_method == 4 && memcmp(req_method, "HEAD", 4) == 0;
    find_boundary(c, hdr_get("content-type"));
    const Hdr *key = hdr_get("sec-websocket-key"), *ver = hdr_get("sec-websocket-version");
    c->upgrade = n_method == 3 && memcmp(req_method, "GET", 3) == 0 && req_minor == 1 &&
                 hdr_has_word(hdr_get("upgrade"), "websocket") && hdr_has_word(conn, "upgrade") &&
                 ver && ver->nvalue == 2 && memcmp(ver->value, "13", 2) == 0 &&
                 key && key->nvalue == 24;
    if (c->upgrade) { memcpy(c->ws_key, key->value, 24); c->ws_key[24] = 0; }
    c->parsed = 1;
    /* large bodies get a deadline proportional to size (>= 16 KiB/s) */
    c->deadline = pw_mono_ms() + S.request_ms + (int64_t)(c->body_len / 16);
    if (c->body_len > c->in.len - c->head_len && !c->continued &&
        hdr_has_word(hdr_get("expect"), "100-continue")) {
      static const char go[] = "HTTP/1.1 100 Continue\r\n\r\n";
      ssize_t ignored = send(c->fd, go, sizeof go - 1, MSG_DONTWAIT);
      (void)ignored;
      c->continued = 1;
    }
  }
  return c->in.len - c->head_len >= c->body_len;
}

static Value lower_text(VM *vm, const char *p, size_t n) {
  char tmp[256];
  if (n > sizeof tmp) n = sizeof tmp;
  for (size_t i = 0; i < n; i++) tmp[i] = (char)tolower((unsigned char)p[i]);
  return pw_text(vm, tmp, n);
}

static Value safe_text(VM *vm, const char *p, size_t n) {
  if (pw_utf8_valid((const unsigned char *)p, n)) return pw_text(vm, p, n);
  /* header bytes >= 0x80 that are not UTF-8: replace, never pass through */
  char *t = por_alloc(n + 1);
  for (size_t i = 0; i < n; i++) t[i] = (unsigned char)p[i] < 0x80 ? p[i] : '?';
  Value v = pw_text(vm, t, n);
  free(t);
  return v;
}

static Value request_event(VM *vm, Conn *c) {
  parse_head(c->in.p, c->head_len); /* already validated; refresh slices */
  Map *ev = map_new(vm, 16);
  vm_push(vm, val_obj(ev));
  pw_map_set(vm, ev, "type", pw_text(vm, "request", 7));
  pw_map_set(vm, ev, "id", val_int(conn_id(c)));
  pw_map_set(vm, ev, "method", pw_text(vm, req_method, n_method));
  pw_map_set(vm, ev, "target", pw_text(vm, req_target, n_target));
  pw_map_set(vm, ev, "remote", pw_text(vm, c->remote, strlen(c->remote)));
  pw_map_set(vm, ev, "upgrade", val_bool(c->upgrade));
  pw_map_set(vm, ev, "multipart", val_bool(c->boundary[0] != 0));
  pw_map_set(vm, ev, "length", val_int((int64_t)c->body_len));
  const char *body = c->in.p + c->head_len;
  int text = !c->boundary[0] && pw_utf8_valid((const unsigned char *)body, c->body_len);
  pw_map_set(vm, ev, "is_text", val_bool(text));
  pw_map_set(vm, ev, "body", pw_text(vm, text ? body : "", text ? c->body_len : 0));
  Map *hm = map_new(vm, 32);
  pw_map_set(vm, ev, "headers", val_obj(hm));
  for (int i = 0; i < n_hdrs; i++) {
    Value k = lower_text(vm, hdrs[i].name, hdrs[i].nname);
    vm_push(vm, k);
    Value old;
    Value v = safe_text(vm, hdrs[i].value, hdrs[i].nvalue);
    vm_push(vm, v);
    if (map_get(hm, k, &old) && is_obj(old, OBJ_STR)) {
      Bytes j = {0};
      bytes_put(&j, ((Str *)old.o)->bytes, (size_t)((Str *)old.o)->len);
      bytes_puts(&j, hdr_is(&hdrs[i], "cookie") ? "; " : ", ");
      bytes_put(&j, ((Str *)v.o)->bytes, (size_t)((Str *)v.o)->len);
      v = pw_text(vm, j.p, j.len);
      vm_push(vm, v);
      map_set(vm, hm, k, v);
      vm_pop(vm);
      bytes_free(&j);
    } else {
      map_set(vm, hm, k, v);
    }
    vm_pop(vm);
    vm_pop(vm);
  }
  c->state = C_APP;
  S.current = (int)(c - S.conns);
  return vm_pop(vm);
}

/* ---- WebSocket frames ------------------------------------------------------ */

static void ws_frame(Conn *c, int op, const char *p, size_t n) {
  unsigned char h[10];
  size_t hn = 2;
  h[0] = (unsigned char)(0x80 | op);
  if (n < 126) h[1] = (unsigned char)n;
  else if (n < 65536) { h[1] = 126; h[2] = (unsigned char)(n >> 8); h[3] = (unsigned char)n; hn = 4; }
  else {
    h[1] = 127;
    for (int i = 0; i < 8; i++) h[2 + i] = (unsigned char)((uint64_t)n >> (56 - 8 * i));
    hn = 10;
  }
  bytes_put(&c->out, h, hn);
  bytes_put(&c->out, p, n);
}

static void flush_out(Conn *c);

static void ws_close(Conn *c, int code) {
  char p[2] = {(char)(code >> 8), (char)code};
  ws_frame(c, 8, p, 2);
  flush_out(c);
  ws_gone(c, code);
}

/* Consume frames; returns 1 when c->msg holds a complete text message. */
static int ws_ready(Conn *c) {
  while (c->state == C_WS && c->in.len >= 2) {
    const unsigned char *h = (const unsigned char *)c->in.p;
    int fin = h[0] >> 7, op = h[0] & 15;
    uint64_t n = h[1] & 127;
    size_t hn = 2;
    if ((h[0] & 0x70) || !(h[1] & 0x80)) { ws_close(c, 1002); return 0; }
    if (n == 126) {
      if (c->in.len < 4) return 0;
      n = (uint64_t)h[2] << 8 | h[3];
      hn = 4;
    } else if (n == 127) {
      if (c->in.len < 10) return 0;
      n = 0;
      for (int i = 0; i < 8; i++) n = n << 8 | h[2 + i];
      hn = 10;
    }
    if (op >= 8 && (!fin || n > 125)) { ws_close(c, 1002); return 0; }
    if (n > (uint64_t)S.max_message || c->msg.len + n > (uint64_t)S.max_message) {
      ws_close(c, 1009);
      return 0;
    }
    if (c->in.len < hn + 4 + n) return 0;
    const unsigned char *mask = h + hn;
    char *data = c->in.p + hn + 4;
    for (size_t i = 0; i < n; i++) data[i] = (char)(data[i] ^ mask[i & 3]);
    size_t used = hn + 4 + (size_t)n;
    int done = 0;
    if (op == 9) ws_frame(c, 10, data, (size_t)n);
    else if (op == 8) {
      int code = n >= 2 ? ((unsigned char)data[0] << 8 | (unsigned char)data[1]) : 1000;
      ws_close(c, code < 1000 || code > 4999 ? 1002 : code);
      return 0;
    } else if (op == 1 || op == 0) {
      if ((op == 1) == c->msg_open) { ws_close(c, 1002); return 0; }
      c->msg_open = 1;
      bytes_put(&c->msg, data, (size_t)n);
      if (fin) {
        c->msg_open = 0;
        done = 1;
        if (!pw_utf8_valid((unsigned char *)c->msg.p, c->msg.len)) { ws_close(c, 1007); return 0; }
      }
    } else if (op != 10) { ws_close(c, op == 2 ? 1003 : 1002); return 0; }
    bytes_drop(&c->in, used);
    if (done) return 1;
  }
  return 0;
}

static Value ws_event(VM *vm, Conn *c, const char *type) {
  Map *ev = map_new(vm, 8);
  vm_push(vm, val_obj(ev));
  pw_map_set(vm, ev, "type", pw_text(vm, type, strlen(type)));
  pw_map_set(vm, ev, "id", val_int(conn_id(c)));
  pw_map_set(vm, ev, "code", val_int(c->close_code));
  pw_map_set(vm, ev, "text", pw_text(vm, c->msg.p ? c->msg.p : "", c->msg.len));
  c->msg.len = 0;
  return vm_pop(vm);
}

/* ---- socket I/O -------------------------------------------------------------- */

static void finish_response(Conn *c) {
  int64_t now = pw_mono_ms();
  if (c->file_fd >= 0) { close(c->file_fd); c->file_fd = -1; }
  c->out.len = c->out_off = 0;
  if (c->drain_after) {
    shutdown(c->fd, SHUT_WR);
    c->in.len = 0;
    c->state = C_DRAIN;
    c->deadline = now + DRAIN_MS;
    return;
  }
  if (!c->keep) { conn_close(c); return; }
  size_t used = c->head_len + c->body_len;
  bytes_drop(&c->in, used < c->in.len ? used : c->in.len);
  if (c->in.cap > 65536 && c->in.len < 1024) { /* release large upload buffers */
    c->in.p = por_realloc(c->in.p, 1024);
    c->in.cap = 1024;
  }
  c->parsed = c->continued = 0;
  c->scanned = c->head_len = c->body_len = 0;
  c->state = C_READ;
  c->deadline = now + (c->in.len ? S.request_ms : S.idle_ms);
}

static void flush_out(Conn *c) {
  for (;;) {
    if (c->out_off < c->out.len) {
      ssize_t w = send(c->fd, c->out.p + c->out_off, c->out.len - c->out_off,
#ifdef MSG_NOSIGNAL
                       MSG_NOSIGNAL
#else
                       0
#endif
      );
      if (w < 0 && errno == EINTR) continue;
      if (w < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return;
      if (w <= 0) {
        if (c->state == C_WS) ws_gone(c, 1006);
        else conn_close(c);
        return;
      }
      c->out_off += (size_t)w;
      if (c->state == C_WRITE) c->deadline = pw_mono_ms() + S.request_ms;
      continue;
    }
    c->out.len = c->out_off = 0;
    if (c->file_left > 0) {
      char chunk[65536];
      ssize_t r = read(c->file_fd, chunk, (size_t)c->file_left < sizeof chunk
                                              ? (size_t)c->file_left : sizeof chunk);
      if (r <= 0) { conn_close(c); return; } /* truncated under us: abort, never pad */
      c->file_left -= r;
      bytes_put(&c->out, chunk, (size_t)r);
      continue;
    }
    if (c->state == C_WRITE) finish_response(c);
    return;
  }
}

static void read_in(Conn *c) {
  char chunk[65536];
  /* bounded per wake-up so one fast sender cannot starve the others */
  for (int i = 0; i < 16; i++) {
    ssize_t r = recv(c->fd, chunk, sizeof chunk, 0);
    if (r < 0 && errno == EINTR) continue;
    if (r < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return;
    if (r <= 0) {
      if (c->state == C_WS) ws_gone(c, 1006);
      else conn_close(c);
      return;
    }
    if (c->state == C_DRAIN) continue;
    if (c->state == C_READ && c->in.len == 0) c->deadline = pw_mono_ms() + S.request_ms;
    c->last_in = pw_mono_ms();
    bytes_put(&c->in, chunk, (size_t)r);
    if (c->state == C_READ && c->parsed && c->in.len - c->head_len >= c->body_len) return;
    if (c->state == C_READ && !c->parsed && (int64_t)c->in.len > S.max_header) return;
    if (c->state == C_WS && (int64_t)c->in.len > S.max_message + 14) return;
  }
}

static int need_server(VM *vm, const char *fn) {
  if (S.open) return 1;
  vm_raise_msg(vm, "net", "%s: no server is listening", fn);
  return 0;
}

/* pw_poll(timeout_ms) -> event Map, or nil on timeout */
static Value n_poll(VM *vm, Value *args, int argc) {
  int64_t timeout;
  if (!pw_arg_int(vm, args, argc, 0, "pw_poll", &timeout) || !need_server(vm, "pw_poll")) return val_nil();
  int64_t until = pw_mono_ms() + (timeout < 0 ? 0 : timeout);
  if (S.current >= 0) reject(&S.conns[S.current], 500); /* handler never answered */
  for (;;) {
    if (got_signal && !S.told) {
      S.told = 1;
      Map *ev = map_new(vm, 2);
      vm_push(vm, val_obj(ev));
      pw_map_set(vm, ev, "type", pw_text(vm, "shutdown", 8));
      return vm_pop(vm);
    }
    /* round-robin over connections that already have a complete unit of work */
    for (int k = 0; k < MAX_CONNS; k++) {
      int i = (S.cursor + k) % MAX_CONNS;
      Conn *c = &S.conns[i];
      Value ev = val_nil();
      if (c->state == C_READ && c->in.len && request_ready(c)) ev = request_event(vm, c);
      else if (c->state == C_WS && ws_ready(c)) ev = ws_event(vm, c, "message");
      if (is_nil(ev) && c->state == C_WS_BYE) {
        c->msg.len = 0;
        ev = ws_event(vm, c, "close");
        conn_close(c);
      }
      if (!is_nil(ev)) { S.cursor = (i + 1) % MAX_CONNS; return ev; }
    }

    static struct pollfd pf[MAX_CONNS + 1];
    static int who[MAX_CONNS + 1];
    int64_t now = pw_mono_ms(), wake = until;
    int n = 0;
    if (S.fd >= 0) { pf[n].fd = S.fd; pf[n].events = POLLIN; who[n++] = -1; }
    for (int i = 0; i < MAX_CONNS; i++) {
      Conn *c = &S.conns[i];
      short ev = 0;
      if (c->state == C_FREE) continue;
      if (c->state == C_WS) {
        if (c->out.len > c->out_off) flush_out(c);
        if (c->state != C_WS) { wake = now; continue; }
        if (now - c->last_in > WS_DEAD_MS) { ws_gone(c, 1006); wake = now; continue; }
        if (now - c->last_in > WS_PING_MS && now - c->last_ping > WS_PING_MS) {
          ws_frame(c, 9, "", 0);
          c->last_ping = now;
        }
        if (now + WS_PING_MS < wake) wake = now + WS_PING_MS;
        ev = POLLIN;
        if (c->out.len > c->out_off) ev |= POLLOUT;
      } else {
        if (now >= c->deadline) {
          /* a half-sent request gets a 408; an idle keep-alive just closes */
          if (c->state == C_READ && c->in.len) { reject(c, 408); wake = now; }
          else { conn_close(c); continue; }
        }
        if (c->deadline < wake) wake = c->deadline;
        ev = c->state == C_WRITE ? POLLOUT : POLLIN;
      }
      pf[n].fd = c->fd;
      pf[n].events = ev;
      who[n++] = i;
    }
    int wait = wake > now ? (int)(wake - now) : 0;
    int rc = poll(pf, (nfds_t)n, wait);
    if (rc < 0 && errno != EINTR) {
      vm_raise_msg(vm, "net", "poll failed: %s", strerror(errno));
      return val_nil();
    }
    int active = 0;
    for (int i = 0; rc > 0 && i < n; i++) {
      if (!pf[i].revents) continue;
      active = 1;
      if (who[i] < 0) { conn_accept(); continue; }
      Conn *c = &S.conns[who[i]];
      if (c->fd != pf[i].fd) continue;
      if (pf[i].revents & POLLIN) read_in(c);
      else if (pf[i].revents & (POLLERR | POLLHUP | POLLNVAL)) {
        if (c->state == C_WS) ws_gone(c, 1006); else conn_close(c);
        continue;
      }
      if ((pf[i].revents & POLLOUT) && c->fd == pf[i].fd) flush_out(c);
    }
    int pending_bye = 0;
    for (int i = 0; i < MAX_CONNS; i++) pending_bye |= S.conns[i].state == C_WS_BYE;
    if (!active && !pending_bye && !got_signal && pw_mono_ms() >= until) return val_nil();
    if (got_signal && S.told && pw_mono_ms() >= until) return val_nil();
  }
}

/* ---- natives: server lifecycle --------------------------------------------- */

static int bind_socket(const char *host, int port, char *err, size_t errsz) {
  struct addrinfo hints, *res = NULL;
  memset(&hints, 0, sizeof hints);
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_flags = AI_PASSIVE | AI_NUMERICSERV;
  char ps[16];
  snprintf(ps, sizeof ps, "%d", port);
  int gai = getaddrinfo(host, ps, &hints, &res);
  if (gai != 0) { snprintf(err, errsz, "cannot resolve '%s': %s", host, gai_strerror(gai)); return -1; }
  int fd = -1;
  for (struct addrinfo *a = res; a && fd < 0; a = a->ai_next) {
    fd = socket(a->ai_family, a->ai_socktype, a->ai_protocol);
    if (fd < 0) continue;
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    if (bind(fd, a->ai_addr, a->ai_addrlen) != 0 || listen(fd, 256) != 0) {
      snprintf(err, errsz, "cannot listen on %s:%d: %s", host, port, strerror(errno));
      close(fd);
      fd = -1;
    }
  }
  freeaddrinfo(res);
  return fd;
}

static int port_of(int fd) {
  struct sockaddr_storage ss;
  socklen_t sl = sizeof ss;
  if (getsockname(fd, (struct sockaddr *)&ss, &sl) != 0) return 0;
  if (ss.ss_family == AF_INET) return ntohs(((struct sockaddr_in *)&ss)->sin_port);
  if (ss.ss_family == AF_INET6) return ntohs(((struct sockaddr_in6 *)&ss)->sin6_port);
  return 0;
}

/* pw_bind(host, port) -> [fd, port]: a listening socket the dev supervisor
 * keeps open across restarts so no connection is ever refused. */
static Value n_bind(VM *vm, Value *args, int argc) {
  Str *host;
  int64_t port;
  if (!pw_arg_cstr(vm, args, argc, 0, "pw_bind", &host) ||
      !pw_arg_int(vm, args, argc, 1, "pw_bind", &port)) return val_nil();
  char err[256] = "cannot listen";
  int fd = port < 0 || port > 65535 ? -1 : bind_socket(host->bytes, (int)port, err, sizeof err);
  if (fd < 0) { vm_raise_msg(vm, "net", "%s", err); return val_nil(); }
  List *l = list_new(vm, 2);
  vm_push(vm, val_obj(l));
  list_push_value(vm, l, val_int(fd));
  list_push_value(vm, l, val_int(port_of(fd)));
  return vm_pop(vm);
}

static int64_t opt_int(Map *m, VM *vm, const char *key, int64_t fallback) {
  Value k = pw_text(vm, key, strlen(key)), v;
  return map_get(m, k, &v) && v.tag == VAL_INT && v.i > 0 ? v.i : fallback;
}

/* pw_serve(host, port, inherited_fd, limits) -> bound port */
static Value n_serve(VM *vm, Value *args, int argc) {
  Str *host;
  Map *opts;
  int64_t port, fd;
  if (!pw_arg_cstr(vm, args, argc, 0, "pw_serve", &host) ||
      !pw_arg_int(vm, args, argc, 1, "pw_serve", &port) ||
      !pw_arg_int(vm, args, argc, 2, "pw_serve", &fd) ||
      !pw_arg_map(vm, args, argc, 3, "pw_serve", &opts)) return val_nil();
  if (S.open) { vm_raise_msg(vm, "net", "a server is already running in this process"); return val_nil(); }
  if (fd < 3) {
    char err[256] = "port must be 0..65535";
    fd = port < 0 || port > 65535 ? -1 : bind_socket(host->bytes, (int)port, err, sizeof err);
    if (fd < 0) { vm_raise_msg(vm, "net", "%s", err); return val_nil(); }
  } else if (port_of((int)fd) == 0) {
    vm_raise_msg(vm, "net", "inherited descriptor is not a listening socket");
    return val_nil();
  }
  set_nonblock((int)fd);
  S.fd = (int)fd;
  S.open = 1;
  S.max_header = opt_int(opts, vm, "max_header", 16384);
  S.max_body = opt_int(opts, vm, "max_body", 1048576);
  S.max_message = opt_int(opts, vm, "max_message", 65536);
  S.request_ms = opt_int(opts, vm, "request_timeout_ms", 15000);
  S.idle_ms = opt_int(opts, vm, "idle_timeout_ms", 30000);
  for (int i = 0; i < MAX_CONNS; i++) S.conns[i].fd = S.conns[i].file_fd = -1;
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_signal; /* no SA_RESTART: poll must wake up */
  sigaction(SIGINT, &sa, NULL);
  sigaction(SIGTERM, &sa, NULL);
  signal(SIGPIPE, SIG_IGN);
  return val_int(port_of((int)fd));
}

/* pw_stop(): refuse new work, tell sockets goodbye, flush for up to 2 s */
static Value n_stop(VM *vm, Value *args, int argc) {
  (void)vm; (void)args; (void)argc;
  if (!S.open) return val_nil();
  S.stopping = 1;
  if (S.fd >= 0) { close(S.fd); S.fd = -1; }
  int64_t until = pw_mono_ms() + 2000;
  for (int i = 0; i < MAX_CONNS; i++) if (S.conns[i].state == C_WS) ws_close(&S.conns[i], 1001);
  for (;;) {
    int busy = 0;
    for (int i = 0; i < MAX_CONNS; i++) {
      Conn *c = &S.conns[i];
      if (c->state == C_WRITE) { c->keep = 0; flush_out(c); }
      busy |= c->state == C_WRITE;
    }
    if (!busy || pw_mono_ms() >= until) break;
    poll(NULL, 0, 10);
  }
  for (int i = 0; i < MAX_CONNS; i++) if (S.conns[i].state != C_FREE) conn_close(&S.conns[i]);
  S.open = 0;
  return val_nil();
}

/* ---- natives: responding ------------------------------------------------------ */

static Conn *awaiting(VM *vm, Value *args, int argc, const char *fn) {
  int64_t id;
  if (!pw_arg_int(vm, args, argc, 0, fn, &id)) return NULL;
  Conn *c = conn_find(id);
  if (!c || c->state != C_APP) {
    vm_raise_msg(vm, "net", "%s: request is not awaiting a response", fn);
    return NULL;
  }
  return c;
}

/* headers: flat [name, value, name, value, ...]. CR, LF and other control
 * characters are refused here, so no caller can split a response. */
static int put_headers(VM *vm, Bytes *b, List *l, const char *fn) {
  if (l->len % 2) { vm_raise_msg(vm, "fault", "%s: headers must be name/value pairs", fn); return 0; }
  for (int i = 0; i < l->len; i += 2) {
    if (!is_obj(l->items[i], OBJ_STR) || !is_obj(l->items[i + 1], OBJ_STR)) {
      vm_raise_msg(vm, "fault", "%s: header names and values must be Text", fn);
      return 0;
    }
    Str *k = (Str *)l->items[i].o, *v = (Str *)l->items[i + 1].o;
    int ok = k->len > 0;
    for (int j = 0; j < k->len; j++) ok &= is_token((unsigned char)k->bytes[j]);
    for (int j = 0; j < v->len; j++) {
      unsigned char ch = (unsigned char)v->bytes[j];
      ok &= (ch >= 0x20 && ch != 0x7f) || ch == '\t';
    }
    if (!ok) { vm_raise_msg(vm, "http", "%s: illegal characters in header '%s'", fn, k->bytes); return 0; }
    if (!strcasecmp(k->bytes, "content-length") || !strcasecmp(k->bytes, "connection") ||
        !strcasecmp(k->bytes, "transfer-encoding") || !strcasecmp(k->bytes, "date")) continue;
    bytes_put(b, k->bytes, (size_t)k->len);
    bytes_puts(b, ": ");
    bytes_put(b, v->bytes, (size_t)v->len);
    bytes_puts(b, "\r\n");
  }
  return 1;
}

static int head_common(VM *vm, Value *args, int argc, const char *fn, Conn **c, int *status) {
  int64_t st;
  List *l;
  *c = awaiting(vm, args, argc, fn);
  if (!*c || !pw_arg_int(vm, args, argc, 1, fn, &st) || !pw_arg_list(vm, args, argc, 2, fn, &l)) return 0;
  if (st < 200 || st > 599) { vm_raise_msg(vm, "http", "%s: invalid status %lld", fn, (long long)st); return 0; }
  begin_response(*c, (int)st);
  *status = (int)st;
  return put_headers(vm, &(*c)->out, l, fn);
}

static void end_head(Conn *c, int status, int64_t length) {
  char tail[96];
  if (status == 204 || status == 304)
    snprintf(tail, sizeof tail, "Connection: %s\r\n\r\n", c->keep ? "keep-alive" : "close");
  else
    snprintf(tail, sizeof tail, "Content-Length: %lld\r\nConnection: %s\r\n\r\n",
             (long long)length, c->keep ? "keep-alive" : "close");
  bytes_puts(&c->out, tail);
}

/* pw_respond(id, status, headers, body) */
static Value n_respond(VM *vm, Value *args, int argc) {
  Conn *c;
  Str *body;
  int status;
  if (!pw_arg_text(vm, args, argc, 3, "pw_respond", &body) ||
      !head_common(vm, args, argc, "pw_respond", &c, &status)) return val_nil();
  end_head(c, status, body->len);
  if (!c->is_head && status != 204 && status != 304) bytes_put(&c->out, body->bytes, (size_t)body->len);
  start_writing(c);
  flush_out(c);
  return val_nil();
}

/* pw_respond_file(id, status, headers, path): streamed in 64 KiB chunks */
static Value n_respond_file(VM *vm, Value *args, int argc) {
  Conn *c;
  Str *path;
  int status;
  if (!pw_arg_cstr(vm, args, argc, 3, "pw_respond_file", &path)) return val_nil();
  if (!awaiting(vm, args, argc, "pw_respond_file")) return val_nil();
  int fd = open(path->bytes, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
  struct stat st;
  if (fd < 0 || fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
    if (fd >= 0) close(fd);
    vm_raise_msg(vm, "io", "cannot send file '%s'", path->bytes);
    return val_nil();
  }
  if (!head_common(vm, args, argc, "pw_respond_file", &c, &status)) { close(fd); return val_nil(); }
  end_head(c, status, st.st_size);
  if (c->is_head || status == 304) close(fd);
  else { c->file_fd = fd; c->file_left = st.st_size; }
  start_writing(c);
  flush_out(c);
  return val_nil();
}

/* pw_upgrade(id) -> Bool: complete the WebSocket handshake */
static Value n_upgrade(VM *vm, Value *args, int argc) {
  Conn *c = awaiting(vm, args, argc, "pw_upgrade");
  if (!c) return val_nil();
  if (!c->upgrade) return val_bool(0);
  char src[96], accept_key[32];
  unsigned char d[20];
  snprintf(src, sizeof src, "%s258EAFA5-E914-47DA-95CA-C5AB0DC85B11", c->ws_key);
  pw_sha1(src, strlen(src), d);
  pw_base64(d, 20, accept_key);
  begin_response(c, 101);
  bytes_puts(&c->out, "Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ");
  bytes_puts(&c->out, accept_key);
  bytes_puts(&c->out, "\r\n\r\n");
  bytes_drop(&c->in, c->head_len + c->body_len);
  c->state = C_WS;
  c->last_in = c->last_ping = pw_mono_ms();
  S.current = -1;
  flush_out(c);
  return val_bool(1);
}

/* pw_ws_send(id, text) -> Bool: false when the peer is gone or too slow */
static Value n_ws_send(VM *vm, Value *args, int argc) {
  int64_t id;
  Str *text;
  if (!pw_arg_int(vm, args, argc, 0, "pw_ws_send", &id) ||
      !pw_arg_text(vm, args, argc, 1, "pw_ws_send", &text)) return val_nil();
  Conn *c = conn_find(id);
  if (!c || c->state != C_WS) return val_bool(0);
  if (c->out.len - c->out_off + (size_t)text->len > WS_OUT_LIMIT) { ws_gone(c, 1008); return val_bool(0); }
  ws_frame(c, 1, text->bytes, (size_t)text->len);
  flush_out(c);
  return val_bool(c->state == C_WS);
}

static Value n_ws_close(VM *vm, Value *args, int argc) {
  int64_t id, code;
  if (!pw_arg_int(vm, args, argc, 0, "pw_ws_close", &id) ||
      !pw_arg_int(vm, args, argc, 1, "pw_ws_close", &code)) return val_nil();
  Conn *c = conn_find(id);
  if (!c || c->state != C_WS) return val_bool(0);
  ws_close(c, code < 1000 || code > 4999 ? 1000 : (int)code);
  return val_bool(1);
}

/* ---- natives: request bodies ---------------------------------------------------- */

static const char *part_param(const char *p, const char *end, const char *name, Bytes *out) {
  size_t nn = strlen(name);
  while (p < end) {
    while (p < end && (*p == ';' || *p == ' ' || *p == '\t')) p++;
    const char *key = p;
    while (p < end && *p != '=' && *p != ';') p++;
    int match = (size_t)(p - key) == nn && strncasecmp(key, name, nn) == 0;
    if (p >= end || *p != '=') continue;
    p++;
    if (p < end && *p == '"') {
      p++;
      out->len = 0;
      while (p < end && *p != '"') {
        if (*p == '\\' && p + 1 < end && p[1] == '"') p++;
        bytes_put(out, p++, 1);
      }
      if (p >= end) return NULL;
      p++;
    } else {
      const char *v = p;
      while (p < end && *p != ';') p++;
      out->len = 0;
      bytes_put(out, v, (size_t)(p - v));
    }
    if (match) return p;
  }
  out->len = 0;
  return NULL;
}

/* pw_multipart(id) -> [{name, filename, type, offset, length}]; `filename` is
 * nil for ordinary fields. Offsets are relative to the request body. */
static Value n_multipart(VM *vm, Value *args, int argc) {
  Conn *c = awaiting(vm, args, argc, "pw_multipart");
  if (!c) return val_nil();
  const char *body = c->in.p + c->head_len, *end = body + c->body_len, *p = body;
  char delim[80];
  int dn = snprintf(delim, sizeof delim, "\r\n--%s", c->boundary);
  List *out = list_new(vm, 8);
  vm_push(vm, val_obj(out));
  Bytes name = {0}, file = {0};
  const char *why = NULL;
  if (!c->boundary_ok) { why = "missing boundary"; goto done; }
  if (c->body_len < (size_t)dn || memcmp(p, delim + 2, (size_t)dn - 2) != 0) { why = "no opening boundary"; goto done; }
  p += dn - 2;
  for (int count = 0;; count++) {
    if (end - p >= 2 && p[0] == '-' && p[1] == '-') break; /* final boundary */
    if (end - p < 2 || p[0] != '\r' || p[1] != '\n') { why = "malformed boundary"; goto done; }
    if (count >= 256) { why = "too many parts"; goto done; }
    p += 2;
    const char *he = memmem(p, (size_t)(end - p), "\r\n\r\n", 4);
    if (!he || he - p > 8192) { why = "malformed part headers"; goto done; }
    const char *data = he + 4;
    const char *stop = memmem(data - 2, (size_t)(end - data) + 2, delim, (size_t)dn);
    if (!stop) { why = "unterminated part"; goto done; }
    const char *next = stop + dn;
    if (stop < data) stop = data; /* empty part: CRLF shared with the header end */
    const char *type = "", *cd = NULL, *cd_end = NULL;
    size_t type_len = 0;
    for (const char *l = p; l < he;) {
      const char *e = memmem(l, (size_t)(he - l) + 2, "\r\n", 2);
      const char *colon = memchr(l, ':', (size_t)(e - l));
      if (!colon) { why = "malformed part header"; goto done; }
      const char *v = colon + 1;
      while (v < e && (*v == ' ' || *v == '\t')) v++;
      if (colon - l == 19 && !strncasecmp(l, "content-disposition", 19)) { cd = v; cd_end = e; }
      else if (colon - l == 12 && !strncasecmp(l, "content-type", 12)) { type = v; type_len = (size_t)(e - v); }
      l = e + 2;
    }
    if (!cd || cd_end - cd < 9 || strncasecmp(cd, "form-data", 9)) { why = "part is not form-data"; goto done; }
    if (!part_param(cd + 9, cd_end, "name", &name)) { why = "part has no name"; goto done; }
    int has_file = part_param(cd + 9, cd_end, "filename", &file) != NULL;
    if (!pw_utf8_valid((unsigned char *)name.p, name.len) ||
        (has_file && !pw_utf8_valid((unsigned char *)file.p, file.len))) { why = "invalid UTF-8 in part name"; goto done; }
    Map *m = map_new(vm, 8);
    vm_push(vm, val_obj(m));
    pw_map_set(vm, m, "name", pw_text(vm, name.p ? name.p : "", name.len));
    pw_map_set(vm, m, "filename", has_file ? pw_text(vm, file.p ? file.p : "", file.len) : val_nil());
    pw_map_set(vm, m, "type", safe_text(vm, type, type_len));
    pw_map_set(vm, m, "offset", val_int(data - body));
    pw_map_set(vm, m, "length", val_int(stop - data));
    list_push_value(vm, out, val_obj(m));
    vm_pop(vm);
    p = next;
  }
done:
  bytes_free(&name);
  bytes_free(&file);
  Value result = vm_pop(vm);
  if (why) { vm_raise_msg(vm, "input", "invalid multipart body: %s", why); return val_nil(); }
  return result;
}

static Conn *body_range(VM *vm, Value *args, int argc, const char *fn, const char **p, size_t *n) {
  int64_t off, len;
  Conn *c = awaiting(vm, args, argc, fn);
  if (!c || !pw_arg_int(vm, args, argc, 1, fn, &off) || !pw_arg_int(vm, args, argc, 2, fn, &len)) return NULL;
  if (off < 0 || len < 0 || off > (int64_t)c->body_len || len > (int64_t)c->body_len - off) {
    vm_raise_msg(vm, "fault", "%s: range is outside the request body", fn);
    return NULL;
  }
  *p = c->in.p + c->head_len + off;
  *n = (size_t)len;
  return c;
}

static Value n_body_text(VM *vm, Value *args, int argc) {
  const char *p;
  size_t n;
  if (!body_range(vm, args, argc, "pw_body_text", &p, &n)) return val_nil();
  if (!pw_utf8_valid((const unsigned char *)p, n)) { vm_raise_msg(vm, "input", "field is not valid UTF-8"); return val_nil(); }
  return pw_text(vm, p, n);
}

/* pw_body_hex(id, offset, length): up to 4 KiB as hex, for type sniffing */
static Value n_body_hex(VM *vm, Value *args, int argc) {
  const char *p;
  size_t n;
  if (!body_range(vm, args, argc, "pw_body_hex", &p, &n)) return val_nil();
  if (n > 4096) n = 4096;
  char *t = por_alloc(n * 2 + 1);
  for (size_t i = 0; i < n; i++) snprintf(t + 2 * i, 3, "%02x", (unsigned char)p[i]);
  Value v = pw_text(vm, t, n * 2);
  free(t);
  return v;
}

/* pw_body_save(id, offset, length, path): never overwrites, never follows a
 * symlink planted at the destination (O_EXCL) */
static Value n_body_save(VM *vm, Value *args, int argc) {
  const char *p;
  size_t n;
  Str *path;
  if (!pw_arg_cstr(vm, args, argc, 3, "pw_body_save", &path) ||
      !body_range(vm, args, argc, "pw_body_save", &p, &n)) return val_nil();
  int fd = open(path->bytes, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
  if (fd < 0) { vm_raise_msg(vm, "io", "cannot create '%s': %s", path->bytes, strerror(errno)); return val_nil(); }
  while (n > 0) {
    ssize_t w = write(fd, p, n);
    if (w < 0 && errno == EINTR) continue;
    if (w <= 0) break;
    p += w;
    n -= (size_t)w;
  }
  if (close(fd) != 0 || n > 0) {
    unlink(path->bytes);
    vm_raise_msg(vm, "io", "cannot write '%s'", path->bytes);
  }
  return val_nil();
}

static const NativeEntry TABLE[] = {
  {"pw_bind", n_bind, 2},
  {"pw_serve", n_serve, 4},
  {"pw_poll", n_poll, 1},
  {"pw_stop", n_stop, 0},
  {"pw_respond", n_respond, 4},
  {"pw_respond_file", n_respond_file, 4},
  {"pw_upgrade", n_upgrade, 1},
  {"pw_ws_send", n_ws_send, 2},
  {"pw_ws_close", n_ws_close, 2},
  {"pw_multipart", n_multipart, 1},
  {"pw_body_text", n_body_text, 3},
  {"pw_body_hex", n_body_hex, 3},
  {"pw_body_save", n_body_save, 4},
  {NULL, NULL, 0}
};

const NativeEntry *pw_http_find(const char *name) {
  for (int i = 0; TABLE[i].name; i++)
    if (strcmp(TABLE[i].name, name) == 0) return &TABLE[i];
  return NULL;
}
