/* libpza's test: test_lib FILE...   (run by .github/test.sh)

   Each file through pza_compress and pza_decompress, damaged and cut .pza
   files refused, a later PZA's told apart; all the files in one stream with
   false signatures between them through the filter, read in pieces of
   several sizes and on 1 and 4 threads: the same stream every time, and
   back; streams found; damaged and cut filter streams: an error or other
   bytes, never a crash; callbacks that fail; four threads at once; inputs made
   to cost time or memory; on Linux, no memory. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "pza.h"
#ifdef _WIN32
#include <windows.h>
#else
#include <pthread.h>
#endif
#ifdef __linux__
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

static int fails, checks;
static void check(int ok, const char *what, const char *name) {
  checks++;
  if (!ok) { fails++; printf("FAIL: %s: %s\n", name, what); }
}

typedef struct { unsigned char *p; size_t n, cap; } buf_t;
static void add(buf_t *b, const void *d, size_t n) {
  if (b->n + n > b->cap) {
    b->cap = 2 * (b->n + n) + 1024;
    b->p = realloc(b->p, b->cap);
    if (!b->p) { puts("no memory"); exit(1); }
  }
  if (n) memcpy(b->p + b->n, d, n);
  b->n += n;
}

typedef struct { const unsigned char *p; size_t n, at, step; int fail; } src_t;
static ptrdiff_t PZA_CALL rd(void *ctx, void *buf, size_t size) {
  src_t *s = ctx;
  if (s->fail && s->at >= s->n / 2) return -1;
  size_t k = s->n - s->at;
  if (k > size) k = size;
  if (s->step && k > s->step) k = s->step;
  if (k) memcpy(buf, s->p + s->at, k);
  s->at += k;
  return (ptrdiff_t)k;
}
static int PZA_CALL wr(void *ctx, const void *buf, size_t size) { add(ctx, buf, size); return 0; }
static int PZA_CALL wr_fail(void *ctx, const void *buf, size_t size) { (void)ctx; (void)buf; (void)size; return -1; }

static int enc(const buf_t *in, size_t step, int threads, buf_t *out) {
  src_t s = {in->p, in->n, 0, step, 0};
  return pza_filter_encode(rd, &s, wr, out, threads);
}
static int dec(const buf_t *in, size_t step, int threads, buf_t *out) {
  src_t s = {in->p, in->n, 0, step, 0};
  return pza_filter_decode(rd, &s, wr, out, threads);
}
static int same(const buf_t *a, const buf_t *b) { return a->n == b->n && (!a->n || !memcmp(a->p, b->p, a->n)); }

static uint32_t seed = 1;
static uint32_t rnd(void) { seed = seed * 1103515245u + 12345u; return seed >> 8; }

/* the filter stream's records; -1 when it is not one */
static long streams(const buf_t *f) {
  size_t p = 5;
  long k = 0;
  while (p < f->n) {
    int t = f->p[p++];
    size_t v[3] = {0, 0, 0};
    if (t == 0xFF) return p == f->n ? k : -1;
    for (int i = 0; i < (t ? 3 : 1); i++)
      for (int sh = 0;; sh += 7) {
        if (p >= f->n) return -1;
        v[i] |= (size_t)(f->p[p] & 0x7F) << sh;
        if (!(f->p[p++] & 0x80)) break;
      }
    if (t) { k++; p += v[0] + v[2]; } else p += v[0];
  }
  return -1;
}

static void one_file(const char *name, const buf_t *f) {
  void *c = 0, *b = 0;
  size_t cn = 0, bn = 0;
  int r = pza_compress(f->p, f->n, &c, &cn, 2);
  check(r == PZA_OK, "pza_compress (every sample gets smaller)", name);
  if (r != PZA_OK) { check(!c, "a buffer with an error", name); return; }
  check(cn < f->n, "not smaller", name);
  check(pza_decompress(c, cn, &b, &bn, 0, 2) == PZA_OK && bn == f->n && !memcmp(b, f->p, bn), "does not come back", name);
  pza_free(b);
  check(pza_decompress(c, cn, &b, &bn, f->n - 1, 1) == PZA_E_MEMORY && !b, "max_size", name);
  unsigned char *d = malloc(cn);
  for (int k = 0; k < 8; k++) {
    size_t n = cn, at = 30 + rnd() % (cn - 30);
    memcpy(d, c, cn);
    if (k & 1) d[at] ^= (unsigned char)(1u << (rnd() & 7)); else n = at;
    r = pza_decompress(d, n, &b, &bn, 0, 1);
    /* a bit the decoder does not need changes nothing: the right bytes */
    check(((r == PZA_E_DATA || r == PZA_E_VERSION || r == PZA_E_MEMORY) && !b) ||
          (r == PZA_OK && (k & 1) && bn == f->n && !memcmp(b, f->p, bn)), "damage not refused", name);
    pza_free(b); b = 0;
  }
  memcpy(d, c, cn); d[4] = 2;
  check(pza_decompress(d, cn, &b, &bn, 0, 1) == PZA_E_VERSION, "a later format", name);
  memcpy(d, c, cn); d[30] = 2;
  check(pza_decompress(d, cn, &b, &bn, 0, 1) == PZA_E_VERSION, "a later codec version", name);
  free(d);
  pza_free(c);
}

/* made to cost time or memory: many headers that lead nowhere, names with
   no end, streams of blocks that hold nothing; through and back as raw */
static void hostile(void) {
  static const char *const NAMES[] = {"names", "short streams", "empty blocks", "empty blocks, cut"};
  for (int k = 0; k < 4; k++) {
    buf_t in = {0}, f = {0}, b = {0};
    if (k >= 2) add(&in, "\x1F\x8B\x08\0\0\0\0\0\0\3", 10);
    for (int i = 0; i < 100000; i++)
      if (k == 0) add(&in, "\x1F\x8B\x08\x08", 4);
      else if (k == 1) add(&in, "\x1F\x8B\x08\0\0\0\0\0\0\3\3\0", 12);
      else add(&in, "\x02\x08\x20\x80\0", 5);      /* four of 10 bits */
    if (k == 2) add(&in, "\3\0", 2);
    check(enc(&in, 0, 2, &f) == PZA_OK && f.n < in.n + 100 && dec(&f, 0, 2, &b) == PZA_OK && same(&b, &in), NAMES[k], "hostile");
    free(in.p); free(f.p); free(b.p);
  }
  /* a zopfli recipe of 1000 iterations, which no PZA writes */
  buf_t z = {0}, b = {0};
  add(&z, "PZAF\1\1\xE0\xD4\3\x64\x0E", 11);   /* 60000 bytes held, 100 of stream */
  add(&z, "\5\2\2\3\0\xE8\7\1\x0F\1\0\0\0\0", 14);
  for (int i = 0; i < 30000; i++) add(&z, "ab", 2);
  add(&z, "\xFF", 1);
  check(dec(&z, 0, 1, &b) == PZA_E_DATA, "a zopfli recipe past the limit", "hostile");
  free(z.p); free(b.p);
}

#ifdef __linux__
/* no memory: a code, never the end of the process */
static void no_memory(const buf_t *in, const buf_t *filtered) {
  unsigned long pages = 0;
  for (int kb = 0; kb < 6000; kb += 150) {
    fflush(stdout);
    pid_t p = fork();
    if (p == 0) {
      FILE *h = fopen("/proc/self/statm", "r");
      if (!h || fscanf(h, "%lu", &pages) != 1) _exit(9);
      fclose(h);
      static unsigned char room[1 << 22];
      buf_t b = {room, 0, sizeof room};
      void *c = 0;
      size_t cn = 0;
      struct rlimit l;
      l.rlim_cur = l.rlim_max = pages * (rlim_t)sysconf(_SC_PAGESIZE) + (rlim_t)kb * 1024;
      setrlimit(RLIMIT_AS, &l);
      int r = pza_compress(in->p, in->n < 20000 ? in->n : 20000, &c, &cn, 1);
      if (r != PZA_OK && r != PZA_E_MEMORY) _exit(10 + r);
      r = enc(in, 0, 1, &b);
      if (r != PZA_OK && r != PZA_E_MEMORY) _exit(20 + r);
      b.n = 0;
      r = dec(filtered, 0, 1, &b);
      _exit(r == PZA_OK || r == PZA_E_MEMORY ? 0 : 30 + r);
    }
    int st = 0;
    waitpid(p, &st, 0);
    if (!WIFEXITED(st) || WEXITSTATUS(st)) printf("%d KB: status %d\n", kb, st);
    check(WIFEXITED(st) && WEXITSTATUS(st) == 0, "ended the process, or a wrong code", "no memory");
  }
}
#endif

typedef struct { const buf_t *in, *want; int ok; } work_t;
static void run(work_t *w) {
  buf_t f = {0}, b = {0};
  w->ok = enc(w->in, 0, 2, &f) == PZA_OK && same(&f, w->want) && dec(&f, 0, 2, &b) == PZA_OK && same(&b, w->in);
  free(f.p); free(b.p);
  /* the .pza of its first bytes too */
  void *c = 0, *d = 0;
  size_t cn = 0, dn = 0, n = w->in->n < 20000 ? w->in->n : 20000;
  if (pza_compress(w->in->p, n, &c, &cn, 2) != PZA_OK || pza_decompress(c, cn, &d, &dn, 0, 2) != PZA_OK
      || dn != n || memcmp(d, w->in->p, n)) w->ok = 0;
  pza_free(c); pza_free(d);
}
#ifdef _WIN32
static DWORD WINAPI worker(LPVOID a) { run(a); return 0; }
#else
static void *worker(void *a) { run(a); return 0; }
#endif

int main(int argc, char **argv) {
  buf_t all = {0}, f0 = {0}, b = {0};
  puts(pza_version());
  for (int i = 1; i < argc; i++) {
    FILE *h = fopen(argv[i], "rb");
    if (!h) { printf("%s?\n", argv[i]); return 1; }
    buf_t f = {0};
    unsigned char t[4096];
    size_t k;
    while ((k = fread(t, 1, sizeof t, h)) > 0) add(&f, t, k);
    fclose(h);
    if (f.n < 1 << 20) one_file(argv[i], &f);
    add(&all, f.p, f.n);
    /* what looks like a header, and what is not one */
    add(&all, "PK\3\4\24\0\0\0\10\0", 10);
    add(&all, "\x1F\x8B\x08\x1C\0\0\0\0\0\3\xFF\xFF", 12);
    add(&all, "PK\3\4PK\3\4\x1F\x8B\x08", 11);
    free(f.p);
  }
  check(enc(&all, 0, 1, &f0) == PZA_OK, "encode", "filter");
  long n = streams(&f0);
  printf("filter: %lu bytes -> %lu, %ld streams\n", (unsigned long)all.n, (unsigned long)f0.n, n);
  check(n > 0, "no stream found", "filter");
  if (getenv("PZA_FILTER_OUT")) {    /* for hash.txt: the same everywhere */
    FILE *h = fopen(getenv("PZA_FILTER_OUT"), "wb");
    check(h && fwrite(f0.p, 1, f0.n, h) == f0.n, "PZA_FILTER_OUT", "filter");
    if (h) fclose(h);
  }
  check(dec(&f0, 0, 1, &b) == PZA_OK && same(&b, &all), "does not come back", "filter");
  if (getenv("PZA_FILTER_IN")) {     /* an earlier release's stream of the same files */
    FILE *h = fopen(getenv("PZA_FILTER_IN"), "rb");
    buf_t f = {0};
    unsigned char t[4096];
    size_t k;
    while (h && (k = fread(t, 1, sizeof t, h)) > 0) add(&f, t, k);
    if (h) fclose(h);
    b.n = 0;
    check(f.n > 0 && dec(&f, 0, 1, &b) == PZA_OK && same(&b, &all), "an earlier release's stream", "PZA_FILTER_IN");
    free(f.p);
  }
  static const size_t STEPS[] = {1, 7, 4096, 100003, 1 << 20};
  for (int i = 0; i < 5; i++) {
    buf_t f = {0};
    b.n = 0;
    check(enc(&all, STEPS[i], 1 + 3 * (i & 1), &f) == PZA_OK && same(&f, &f0), "another stream when read in pieces", "filter");
    check(dec(&f, STEPS[i], 4 - 3 * (i & 1), &b) == PZA_OK && same(&b, &all), "pieces do not come back", "filter");
    free(f.p);
  }
  /* nothing, and next to nothing */
  for (size_t k = 0; k < 40; k++) {
    buf_t in = {all.p, k < all.n ? k : all.n, 0}, f = {0};
    b.n = 0;
    check(enc(&in, 0, 1, &f) == PZA_OK && dec(&f, 0, 1, &b) == PZA_OK && same(&b, &in), "a short input", "filter");
    free(f.p);
  }
  /* cut inputs: a stream that stops in the middle */
  for (int k = 0; k < 40; k++) {
    buf_t in = {all.p, rnd() % all.n, 0}, f = {0};
    b.n = 0;
    check(enc(&in, 0, 2, &f) == PZA_OK && dec(&f, 0, 2, &b) == PZA_OK && same(&b, &in), "a cut input", "filter");
    free(f.p);
  }
  /* damage: an error or other bytes */
  for (int k = 0; k < 200; k++) {
    buf_t d = {0};
    size_t at = rnd() % (f0.n < 60000 || (k & 2) ? f0.n : 60000);
    add(&d, f0.p, f0.n);
    if (k & 1) d.p[at] ^= (unsigned char)(1u << (rnd() & 7)); else d.n = at;
    b.n = 0;
    int r = dec(&d, 0, 2, &b);
    check((k & 1) || r == PZA_E_DATA, "a cut filter stream", "filter");
    check(r == PZA_OK || r == PZA_E_DATA || r == PZA_E_VERSION || r == PZA_E_MEMORY, "a damaged filter stream", "filter");
    free(d.p);
  }
  {
    buf_t d = {0};
    add(&d, f0.p, f0.n);
    b.n = 0; d.p[4] = 2; check(dec(&d, 0, 1, &b) == PZA_E_VERSION, "a later version", "filter");
    b.n = 0; d.p[4] = 1; d.p[5] = 2; check(dec(&d, 0, 1, &b) == PZA_E_VERSION, "a later record", "filter");
    src_t s = {all.p, all.n, 0, 1000, 1};
    b.n = 0; check(pza_filter_encode(rd, &s, wr, &b, 1) == PZA_E_READ, "a read that fails", "encode");
    src_t s2 = {f0.p, f0.n, 0, 1000, 1};
    b.n = 0; check(pza_filter_decode(rd, &s2, wr, &b, 1) == PZA_E_READ, "a read that fails", "decode");
    src_t s3 = {all.p, all.n, 0, 0, 0}, s4 = {f0.p, f0.n, 0, 0, 0};
    check(pza_filter_encode(rd, &s3, wr_fail, 0, 1) == PZA_E_WRITE, "a write that fails", "encode");
    check(pza_filter_decode(rd, &s4, wr_fail, 0, 1) == PZA_E_WRITE, "a write that fails", "decode");
    check(pza_filter_encode(0, 0, wr, &b, 1) == PZA_E_ARG, "a null callback", "encode");
    check(pza_compress(all.p, all.n, 0, 0, 1) == PZA_E_ARG, "a null pointer", "pza_compress");
    free(d.p);
  }
  {
    work_t w[4];
    for (int i = 0; i < 4; i++) { w[i].in = &all; w[i].want = &f0; w[i].ok = 0; }
#ifdef _WIN32
    HANDLE h[4];
    for (int i = 0; i < 4; i++) h[i] = CreateThread(0, 0, worker, &w[i], 0, 0);
    WaitForMultipleObjects(4, h, TRUE, INFINITE);
#else
    pthread_t h[4];
    for (int i = 0; i < 4; i++) pthread_create(&h[i], 0, worker, &w[i]);
    for (int i = 0; i < 4; i++) pthread_join(h[i], 0);
#endif
    for (int i = 0; i < 4; i++) check(w[i].ok, "four at once", "filter");
  }
  hostile();
#ifdef __linux__
  no_memory(&all, &f0);
#endif
  free(all.p); free(f0.p); free(b.p);
  printf("libpza: %d checks, %d failures\n", checks, fails);
  return fails != 0;
}
