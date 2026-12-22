/* Cryptographic primitives the POORIA standard library does not provide.
 *
 * SHA-1 (WebSocket handshake only), SHA-256 (FIPS 180-4), HMAC (RFC 2104),
 * PBKDF2 (RFC 8018) and scrypt (RFC 7914). tests/runtime_test.py checks all
 * of them against Python's hashlib/OpenSSL and published vectors.
 */
#define _POSIX_C_SOURCE 200809L
#include "pw_native.h"
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

static void wipe(void *p, size_t n) {
  volatile unsigned char *v = p;
  while (n--) *v++ = 0;
}

int pw_random(unsigned char *buf, size_t n) {
  int fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
  if (fd < 0) return 0;
  size_t got = 0;
  while (got < n) {
    ssize_t r = read(fd, buf + got, n - got);
    if (r < 0 && errno == EINTR) continue;
    if (r <= 0) { close(fd); return 0; }
    got += (size_t)r;
  }
  close(fd);
  return 1;
}

/* ---- SHA-256 ----------------------------------------------------------- */

typedef struct { uint32_t h[8]; uint64_t total; unsigned char buf[64]; size_t n; } Sha;

static const uint32_t K[64] = {
  0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
  0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
  0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
  0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
  0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
  0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
  0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
  0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};

#define ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
#define ROL(x, n) (((x) << (n)) | ((x) >> (32 - (n))))

static uint32_t be32(const unsigned char *p) {
  return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}
static void put32(unsigned char *p, uint32_t v) {
  p[0] = (unsigned char)(v >> 24); p[1] = (unsigned char)(v >> 16);
  p[2] = (unsigned char)(v >> 8);  p[3] = (unsigned char)v;
}

static void sha_block(uint32_t h[8], const unsigned char *p) {
  uint32_t w[64];
  for (int i = 0; i < 16; i++) w[i] = be32(p + 4 * i);
  for (int i = 16; i < 64; i++) {
    uint32_t a = w[i - 15], b = w[i - 2];
    w[i] = w[i - 16] + (ROR(a, 7) ^ ROR(a, 18) ^ (a >> 3)) + w[i - 7] +
           (ROR(b, 17) ^ ROR(b, 19) ^ (b >> 10));
  }
  uint32_t s[8];
  memcpy(s, h, sizeof s);
  for (int i = 0; i < 64; i++) {
    uint32_t t1 = s[7] + (ROR(s[4], 6) ^ ROR(s[4], 11) ^ ROR(s[4], 25)) +
                  ((s[4] & s[5]) ^ (~s[4] & s[6])) + K[i] + w[i];
    uint32_t t2 = (ROR(s[0], 2) ^ ROR(s[0], 13) ^ ROR(s[0], 22)) +
                  ((s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2]));
    s[7] = s[6]; s[6] = s[5]; s[5] = s[4]; s[4] = s[3] + t1;
    s[3] = s[2]; s[2] = s[1]; s[1] = s[0]; s[0] = t1 + t2;
  }
  for (int i = 0; i < 8; i++) h[i] += s[i];
}

static void sha_init(Sha *c) {
  static const uint32_t iv[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,
                                 0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
  memcpy(c->h, iv, sizeof iv);
  c->total = 0;
  c->n = 0;
}
static void sha_update(Sha *c, const void *data, size_t n) {
  const unsigned char *p = data;
  c->total += n;
  while (n > 0) {
    if (c->n == 0 && n >= 64) { sha_block(c->h, p); p += 64; n -= 64; continue; }
    size_t take = 64 - c->n < n ? 64 - c->n : n;
    memcpy(c->buf + c->n, p, take);
    c->n += take; p += take; n -= take;
    if (c->n == 64) { sha_block(c->h, c->buf); c->n = 0; }
  }
}
static void sha_final(Sha *c, unsigned char out[32]) {
  uint64_t bits = c->total * 8;
  unsigned char pad = 0x80, zero = 0, len[8];
  sha_update(c, &pad, 1);
  while (c->n != 56) sha_update(c, &zero, 1);
  put32(len, (uint32_t)(bits >> 32));
  put32(len + 4, (uint32_t)bits);
  sha_update(c, len, 8);
  for (int i = 0; i < 8; i++) put32(out + 4 * i, c->h[i]);
}

void pw_sha256(const void *data, size_t n, unsigned char out[32]) {
  Sha c;
  sha_init(&c);
  sha_update(&c, data, n);
  sha_final(&c, out);
}

/* HMAC with precomputed inner/outer states so PBKDF2 pays the key setup once */
typedef struct { Sha in, out; } Hmac;

static void hmac_init(Hmac *h, const void *key, size_t n) {
  unsigned char k[64] = {0}, x[64];
  if (n > 64) pw_sha256(key, n, k);
  else if (n) memcpy(k, key, n);
  for (int i = 0; i < 64; i++) x[i] = k[i] ^ 0x36;
  sha_init(&h->in);
  sha_update(&h->in, x, 64);
  for (int i = 0; i < 64; i++) x[i] = k[i] ^ 0x5c;
  sha_init(&h->out);
  sha_update(&h->out, x, 64);
  wipe(k, sizeof k);
  wipe(x, sizeof x);
}
static void hmac_run(const Hmac *h, const void *a, size_t na, const void *b,
                     size_t nb, unsigned char out[32]) {
  Sha c = h->in;
  sha_update(&c, a, na);
  if (nb) sha_update(&c, b, nb);
  sha_final(&c, out);
  c = h->out;
  sha_update(&c, out, 32);
  sha_final(&c, out);
}

static void pbkdf2(const void *pass, size_t np, const unsigned char *salt, size_t ns,
                   uint32_t iters, unsigned char *out, size_t n) {
  Hmac h;
  hmac_init(&h, pass, np);
  for (uint32_t block = 1; n > 0; block++) {
    unsigned char idx[4], u[32], t[32];
    put32(idx, block);
    hmac_run(&h, salt, ns, idx, 4, u);
    memcpy(t, u, 32);
    for (uint32_t i = 1; i < iters; i++) {
      hmac_run(&h, u, 32, NULL, 0, u);
      for (int k = 0; k < 32; k++) t[k] ^= u[k];
    }
    size_t take = n < 32 ? n : 32;
    memcpy(out, t, take);
    out += take;
    n -= take;
  }
  wipe(&h, sizeof h);
}

/* ---- scrypt (RFC 7914) ------------------------------------------------- */

static uint32_t le32(const unsigned char *p) {
  return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static void salsa8(uint32_t b[16]) {
  uint32_t x[16];
  memcpy(x, b, 64);
#define QR(a, bb, c, d) \
  x[bb] ^= ROL(x[a] + x[d], 7);  x[c] ^= ROL(x[bb] + x[a], 9); \
  x[d] ^= ROL(x[c] + x[bb], 13); x[a] ^= ROL(x[d] + x[c], 18)
  for (int i = 0; i < 4; i++) {
    QR(0, 4, 8, 12); QR(5, 9, 13, 1); QR(10, 14, 2, 6); QR(15, 3, 7, 11);
    QR(0, 1, 2, 3);  QR(5, 6, 7, 4);  QR(10, 11, 8, 9); QR(15, 12, 13, 14);
  }
#undef QR
  for (int i = 0; i < 16; i++) b[i] += x[i];
}

/* in and out must not overlap; 2*r blocks of 16 words */
static void block_mix(const uint32_t *in, uint32_t *out, size_t r) {
  uint32_t x[16];
  memcpy(x, in + (2 * r - 1) * 16, 64);
  for (size_t i = 0; i < 2 * r; i++) {
    for (int k = 0; k < 16; k++) x[k] ^= in[i * 16 + (size_t)k];
    salsa8(x);
    memcpy(out + ((i / 2) + (i & 1 ? r : 0)) * 16, x, 64);
  }
}

static int scrypt(const void *pass, size_t np, const unsigned char *salt, size_t ns,
                  size_t N, size_t r, size_t p, unsigned char *out, size_t n) {
  size_t words = 32 * r, bytes = words * 4;
  unsigned char *b = malloc(bytes * p);
  uint32_t *v = malloc(bytes * N);
  uint32_t *x = malloc(bytes * 2);
  if (!b || !v || !x) { free(b); free(v); free(x); return 0; }
  pbkdf2(pass, np, salt, ns, 1, b, bytes * p);
  for (size_t lane = 0; lane < p; lane++) {
    unsigned char *lb = b + lane * bytes;
    uint32_t *cur = x, *next = x + words;
    for (size_t i = 0; i < words; i++) cur[i] = le32(lb + 4 * i);
    for (size_t i = 0; i < N; i++) {
      memcpy(v + i * words, cur, bytes);
      block_mix(cur, next, r);
      uint32_t *t = cur; cur = next; next = t;
    }
    for (size_t i = 0; i < N; i++) {
      size_t j = cur[(2 * r - 1) * 16] & (N - 1); /* N is a power of two */
      for (size_t k = 0; k < words; k++) cur[k] ^= v[j * words + k];
      block_mix(cur, next, r);
      uint32_t *t = cur; cur = next; next = t;
    }
    for (size_t i = 0; i < words; i++) {
      lb[4 * i] = (unsigned char)cur[i];
      lb[4 * i + 1] = (unsigned char)(cur[i] >> 8);
      lb[4 * i + 2] = (unsigned char)(cur[i] >> 16);
      lb[4 * i + 3] = (unsigned char)(cur[i] >> 24);
    }
  }
  pbkdf2(pass, np, b, bytes * p, 1, out, n);
  wipe(b, bytes * p);
  wipe(x, bytes * 2);
  free(b); free(v); free(x);
  return 1;
}

/* ---- SHA-1: WebSocket Sec-WebSocket-Accept only ------------------------- */

void pw_sha1(const void *data, size_t n, unsigned char out[20]) {
  uint32_t h[5] = {0x67452301,0xEFCDAB89,0x98BADCFE,0x10325476,0xC3D2E1F0};
  size_t total = ((n + 8) / 64 + 1) * 64;
  unsigned char *m = por_calloc(total, 1);
  memcpy(m, data, n);
  m[n] = 0x80;
  put32(m + total - 8, (uint32_t)((uint64_t)n * 8 >> 32));
  put32(m + total - 4, (uint32_t)((uint64_t)n * 8));
  for (size_t off = 0; off < total; off += 64) {
    uint32_t w[80];
    for (int i = 0; i < 16; i++) w[i] = be32(m + off + 4 * (size_t)i);
    for (int i = 16; i < 80; i++) w[i] = ROL(w[i-3] ^ w[i-8] ^ w[i-14] ^ w[i-16], 1);
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
    for (int i = 0; i < 80; i++) {
      uint32_t f, k;
      if (i < 20)      { f = (b & c) | (~b & d);          k = 0x5A827999; }
      else if (i < 40) { f = b ^ c ^ d;                   k = 0x6ED9EBA1; }
      else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC; }
      else             { f = b ^ c ^ d;                   k = 0xCA62C1D6; }
      uint32_t t = ROL(a, 5) + f + e + k + w[i];
      e = d; d = c; c = ROL(b, 30); b = a; a = t;
    }
    h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e;
  }
  free(m);
  for (int i = 0; i < 5; i++) put32(out + 4 * i, h[i]);
}

size_t pw_base64(const unsigned char *in, size_t n, char *out) {
  static const char A[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  size_t o = 0;
  for (size_t i = 0; i < n; i += 3) {
    uint32_t v = (uint32_t)in[i] << 16 | (i + 1 < n ? (uint32_t)in[i + 1] << 8 : 0) |
                 (i + 2 < n ? in[i + 2] : 0);
    out[o++] = A[v >> 18];
    out[o++] = A[v >> 12 & 63];
    out[o++] = i + 1 < n ? A[v >> 6 & 63] : '=';
    out[o++] = i + 2 < n ? A[v & 63] : '=';
  }
  out[o] = 0;
  return o;
}

/* ---- natives ----------------------------------------------------------- */

static void hex(const unsigned char *in, size_t n, char *out) {
  static const char d[] = "0123456789abcdef";
  for (size_t i = 0; i < n; i++) { out[2 * i] = d[in[i] >> 4]; out[2 * i + 1] = d[in[i] & 15]; }
  out[2 * n] = 0;
}
static int unhex(const char *in, size_t n, unsigned char *out) {
  for (size_t i = 0; i < n; i++) {
    unsigned v = 0;
    for (int k = 0; k < 2; k++) {
      char c = in[2 * i + (size_t)k];
      v <<= 4;
      if (c >= '0' && c <= '9') v |= (unsigned)(c - '0');
      else if (c >= 'a' && c <= 'f') v |= (unsigned)(c - 'a' + 10);
      else return 0;
    }
    out[i] = (unsigned char)v;
  }
  return 1;
}

/* pw_random_token(bytes) -> lowercase hex of CSPRNG output */
static Value n_random_token(VM *vm, Value *args, int argc) {
  int64_t n;
  if (!pw_arg_int(vm, args, argc, 0, "pw_random_token", &n)) return val_nil();
  if (n < 1 || n > 256) { vm_raise_msg(vm, "fault", "pw_random_token: size must be 1..256"); return val_nil(); }
  unsigned char raw[256];
  char text[513];
  if (!pw_random(raw, (size_t)n)) { vm_raise_msg(vm, "io", "operating-system entropy unavailable"); return val_nil(); }
  hex(raw, (size_t)n, text);
  wipe(raw, sizeof raw);
  return pw_text(vm, text, (size_t)n * 2);
}

static Value n_sha256(VM *vm, Value *args, int argc) {
  Str *s;
  if (!pw_arg_text(vm, args, argc, 0, "pw_sha256", &s)) return val_nil();
  unsigned char d[32];
  char text[65];
  pw_sha256(s->bytes, (size_t)s->len, d);
  hex(d, 32, text);
  return pw_text(vm, text, 64);
}

static Value n_sha256_file(VM *vm, Value *args, int argc) {
  Str *path;
  if (!pw_arg_cstr(vm, args, argc, 0, "pw_sha256_file", &path)) return val_nil();
  FILE *f = fopen(path->bytes, "rb");
  if (!f) { vm_raise_msg(vm, "io", "cannot read '%s'", path->bytes); return val_nil(); }
  Sha c;
  sha_init(&c);
  unsigned char buf[16384], d[32];
  size_t n;
  while ((n = fread(buf, 1, sizeof buf, f)) > 0) sha_update(&c, buf, n);
  int err = ferror(f);
  fclose(f);
  if (err) { vm_raise_msg(vm, "io", "cannot read '%s'", path->bytes); return val_nil(); }
  sha_final(&c, d);
  char text[65];
  hex(d, 32, text);
  return pw_text(vm, text, 64);
}

static Value n_hmac(VM *vm, Value *args, int argc) {
  Str *key, *msg;
  if (!pw_arg_text(vm, args, argc, 0, "pw_hmac_sha256", &key) ||
      !pw_arg_text(vm, args, argc, 1, "pw_hmac_sha256", &msg)) return val_nil();
  Hmac h;
  unsigned char d[32];
  char text[65];
  hmac_init(&h, key->bytes, (size_t)key->len);
  hmac_run(&h, msg->bytes, (size_t)msg->len, NULL, 0, d);
  wipe(&h, sizeof h);
  hex(d, 32, text);
  return pw_text(vm, text, 64);
}

static int equal_ct(const unsigned char *a, const unsigned char *b, size_t n) {
  volatile unsigned char diff = 0;
  for (size_t i = 0; i < n; i++) diff |= (unsigned char)(a[i] ^ b[i]);
  return diff == 0;
}

static Value n_equal(VM *vm, Value *args, int argc) {
  Str *a, *b;
  if (!pw_arg_text(vm, args, argc, 0, "pw_constant_equal", &a) ||
      !pw_arg_text(vm, args, argc, 1, "pw_constant_equal", &b)) return val_nil();
  if (a->len != b->len) return val_bool(0);
  return val_bool(equal_ct((unsigned char *)a->bytes, (unsigned char *)b->bytes, (size_t)a->len));
}

static Value n_scrypt(VM *vm, Value *args, int argc) {
  Str *pass, *salt;
  int64_t N, r, p;
  if (!pw_arg_text(vm, args, argc, 0, "pw_scrypt", &pass) ||
      !pw_arg_text(vm, args, argc, 1, "pw_scrypt", &salt) ||
      !pw_arg_int(vm, args, argc, 2, "pw_scrypt", &N) ||
      !pw_arg_int(vm, args, argc, 3, "pw_scrypt", &r) ||
      !pw_arg_int(vm, args, argc, 4, "pw_scrypt", &p)) return val_nil();
  /* 128*N*r is capped at 256 MiB: parameters come from stored hashes */
  if (N < 2 || (N & (N - 1)) || N > 1 << 20 || r < 1 || r > 32 || p < 1 || p > 16 ||
      N * r * 128 > 256ll * 1024 * 1024) {
    vm_raise_msg(vm, "fault", "pw_scrypt: unsupported cost parameters");
    return val_nil();
  }
  unsigned char raw[64], key[32];
  if (salt->len < 2 || salt->len > 128 || salt->len % 2 ||
      !unhex(salt->bytes, (size_t)salt->len / 2, raw)) {
    vm_raise_msg(vm, "fault", "pw_scrypt: salt must be lowercase hex, 1..64 bytes");
    return val_nil();
  }
  if (!scrypt(pass->bytes, (size_t)pass->len, raw, (size_t)salt->len / 2, (size_t)N,
              (size_t)r, (size_t)p, key, sizeof key)) {
    vm_raise_msg(vm, "fault", "pw_scrypt: out of memory");
    return val_nil();
  }
  char text[65];
  hex(key, 32, text);
  wipe(key, sizeof key);
  return pw_text(vm, text, 64);
}

static const NativeEntry TABLE[] = {
  {"pw_random_token", n_random_token, 1},
  {"pw_sha256", n_sha256, 1},
  {"pw_sha256_file", n_sha256_file, 1},
  {"pw_hmac_sha256", n_hmac, 2},
  {"pw_constant_equal", n_equal, 2},
  {"pw_scrypt", n_scrypt, 5},
  {NULL, NULL, 0}
};

const NativeEntry *pw_crypto_find(const char *name) {
  for (int i = 0; TABLE[i].name; i++)
    if (strcmp(TABLE[i].name, name) == 0) return &TABLE[i];
  return NULL;
}
