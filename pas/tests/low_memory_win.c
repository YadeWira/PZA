/* libpza or the zpaq-std plugin with little memory left, on Windows: a call
   may fail, with its error, but never end the host's process, damage its
   heap, hang or give wrong bytes, and the next call, with memory again,
   works (vendor/pja/pas/pjareserve.pas; check_low_memory.py is
   Linux's). From PJA's pas/tests/low_memory_win.c.

       low_memory_win <pza.dll> <file> <threads> <from KB> <to KB> <step KB>

   (steps of 200 KB at most up to 8 MB: most of what goes wrong is there).
   The file is compressed and decompressed once for each limit, in a process
   of its own that puts itself in a job object: it may commit so many KB more
   than it has. After the call, HeapValidate on the process heap, which is
   the library's too; then the same call without the limit. Up to 0.2.1
   some of these ended in a damaged heap. Writes <file>.st (the stream).
   A process that ends with e2 (FreePascal's error 226, a thread without
   memory for its threadvars) is run again, and fails if it does so three
   times in a row: between giving a new thread its room and its taking it,
   another thread may take it, which cannot be closed from here (one call in
   a thousand or two, with 2.8 to 2.9 MB left). They are counted.
   Built with MinGW: gcc -O1 -static low_memory_win.c -lpsapi */
#define _WIN32_WINNT 0x0601
#define PSAPI_VERSION 1
#include <windows.h>
#include <psapi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { OK, FAILED = 10, HEAP = 80, WRONG, AFTER, HANG, BROKEN = 90, PAR = 4, FINE = 200, FINE_TO = 8000, NO_THREADVARS = 226 };

typedef struct {
  int abi; const char *name, *library; int min_level, max_level;
  size_t (*bound)(size_t, int);
  long long (*compress)(const void *, size_t, void *, size_t, int);
  long long (*decompress)(const void *, size_t, void *, size_t, int);
  void *query, *data;
} codec;

static int (*pza_compress)(const void *, size_t, void **, size_t *, int);
static int (*pza_decompress)(const void *, size_t, void **, size_t *, size_t, int);
static void (*pza_free)(void *);
static const codec *pza1;                    /* the plugin's, or NULL: libpza */
static int threads;
static unsigned char *in, *st, *room;
static size_t inSize, stSize, roomSize;

static unsigned char *whole(const char *name, size_t *size) {
  FILE *f = fopen(name, "rb");
  if (!f) { fprintf(stderr, "%s: not opened\n", name); exit(BROKEN); }
  fseek(f, 0, SEEK_END); *size = ftell(f); rewind(f);
  unsigned char *b = malloc(*size + 1);
  if (!b || fread(b, 1, *size, f) != *size) exit(BROKEN);
  fclose(f);
  return b;
}

static void load(const char *dll) {
  HMODULE h = LoadLibraryA(dll);
  if (!h) { fprintf(stderr, "%s: not loaded, error %lu\n", dll, GetLastError()); exit(BROKEN); }
  const codec *(*list)(int) = (void *)GetProcAddress(h, "zpaqstd_codecs_v1");
  if (list) {
    void (*set)(int) = (void *)GetProcAddress(h, "zpaqstd_threads_v1");
    if (set) set(threads);
    for (int i = 0; (pza1 = list(i)) && strcmp(pza1->name, "pza1"); i++) {}
    if (!pza1) exit(BROKEN);
  } else {
    pza_compress = (void *)GetProcAddress(h, "pza_compress");
    pza_decompress = (void *)GetProcAddress(h, "pza_decompress");
    pza_free = (void *)GetProcAddress(h, "pza_free");
    if (!pza_compress || !pza_decompress || !pza_free) exit(BROKEN);
  }
}

/* 0, or the library's error; a libpza buffer is the caller's to free */
static int call(int back, void **out, size_t *size) {
  if (!pza1) return back ? pza_decompress(st, stSize, out, size, 0, threads)
                         : pza_compress(in, inSize, out, size, threads);
  long long r = back ? pza1->decompress(st, stSize, room, inSize, pza1->max_level)
                     : pza1->compress(in, inSize, room, roomSize, pza1->max_level);
  *out = room; *size = r < 0 ? 0 : (size_t)r;
  return r < 0 ? (int)-r : 0;
}

static int right(int back, const void *out, size_t size) {
  return back ? size == inSize && !memcmp(out, in, size) : size == stSize && !memcmp(out, st, size);
}

/* room for kb more than the process has now; below 0, no limit */
static void limit(HANDLE job, long kb) {
  static JOBOBJECT_EXTENDED_LIMIT_INFORMATION l;
  l.BasicLimitInformation.LimitFlags = kb < 0 ? 0 : JOB_OBJECT_LIMIT_PROCESS_MEMORY;
  if (kb >= 0) {
    PROCESS_MEMORY_COUNTERS m;
    GetProcessMemoryInfo(GetCurrentProcess(), &m, sizeof m);
    l.ProcessMemoryLimit = m.PagefileUsage + (size_t)kb * 1024;
  }
  if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &l, sizeof l)) ExitProcess(BROKEN);
}

/* the call in a process of its own */
static int start(char **argv, long kb, int back, PROCESS_INFORMATION *p) {
  char line[2000]; STARTUPINFOA si = { sizeof si };
  snprintf(line, sizeof line, "\"%s\" \"%s\" \"%s\" %d %ld 0 0 %d", argv[0], argv[1], argv[2], threads, kb, back);
  /* out of a job this process may be in: before Windows 8 a process has one */
  return CreateProcessA(NULL, line, NULL, NULL, FALSE, CREATE_BREAKAWAY_FROM_JOB, NULL, NULL, &si, p) ||
         CreateProcessA(NULL, line, NULL, NULL, FALSE, 0, NULL, NULL, &si, p);
}

static DWORD ended(PROCESS_INFORMATION *p, double *cpu) {
  DWORD code;
  if (WaitForSingleObject(p->hProcess, 60000)) {
    FILETIME a, b, k, u;
    GetProcessTimes(p->hProcess, &a, &b, &k, &u);
    *cpu = (k.dwLowDateTime + (double)u.dwLowDateTime) / 1e7;
    TerminateProcess(p->hProcess, HANG);
    WaitForSingleObject(p->hProcess, 5000);
  }
  GetExitCodeProcess(p->hProcess, &code);
  CloseHandle(p->hProcess); CloseHandle(p->hThread);
  return code;
}

static int child(const char *dll, int back, long kb) {
  void *out = NULL; size_t size = 0;
  HANDLE job = CreateJobObjectA(NULL, NULL);
  if (!AssignProcessToJobObject(job, GetCurrentProcess())) return BROKEN;
  load(dll);
  limit(job, kb);
  int r = call(back, &out, &size);
  limit(job, -1);
  int code = r ? FAILED + (r < 50 ? r : 50) : right(back, out, size) ? OK : WRONG;
  if (!r && !pza1) pza_free(out);
  if (!HeapValidate(GetProcessHeap(), 0, NULL)) return HEAP;
  if (code != WRONG && (call(back, &out, &size) || !right(back, out, size))) return AFTER;
  return code;
}

int main(int argc, char **argv) {
  SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
  if (argc < 7) { fprintf(stderr, "low_memory_win <pza.dll> <file> <threads> <from KB> <to KB> <step KB>\n"); return 2; }
  const char *dll = argv[1], *file = argv[2];
  char name[600]; void *out = NULL; size_t size = 0;
  threads = atoi(argv[3]);
  snprintf(name, sizeof name, "%s.st", file);
  in = whole(file, &inSize);
  roomSize = 2 * inSize + 65536; room = malloc(roomSize); memset(room, 1, roomSize);
  if (argc > 7) {
    st = whole(name, &stSize);
    /* not exit: what the library does at the end is not the test */
    TerminateProcess(GetCurrentProcess(), child(dll, atoi(argv[7]), atol(argv[4])));
  }
  load(dll);
  if (call(0, &out, &size)) { printf("FAIL: %s is not taken\n", file); return 1; }
  FILE *f = fopen(name, "wb");
  if (!f || fwrite(out, 1, size, f) != size || fclose(f)) return BROKEN;

  long from = atol(argv[4]), to = atol(argv[5]), step = atol(argv[6]);
  int calls = 0, fitted = 0, bad = 0, again = 0;
  for (int back = 0; back < 2; back++) {
    int calls0 = calls, fitted0 = fitted;
    for (long kb = from; kb <= to;) {
      PROCESS_INFORMATION p[PAR]; long at[PAR]; int n = 0;
      for (; n < PAR && kb <= to; n++, kb += kb < FINE_TO && step > FINE ? FINE : step) {
        at[n] = kb;
        if (!start(argv, kb, back, &p[n])) { printf("FAIL: no process, error %lu\n", GetLastError()); return 1; }
      }
      for (int i = 0; i < n; i++) {
        double cpu = 0;
        DWORD code = ended(&p[i], &cpu);
        for (int k = 0; k < 2 && code == NO_THREADVARS; k++) {
          printf("again: %s, %s, %ld KB left: a thread without memory for its threadvars\n",
                 file, back ? "decompress" : "compress", at[i]);
          again++;
          if (!start(argv, at[i], back, &p[i])) { printf("FAIL: no process, error %lu\n", GetLastError()); return 1; }
          code = ended(&p[i], &cpu);
        }
        calls++;
        if (code == OK) { fitted++; continue; }
        if (code > FAILED && code < HEAP) continue;
        bad++;
        printf("FAIL: %s, %s, %d threads, %ld KB left: ", file, back ? "decompress" : "compress", threads, at[i]);
        if (code == HEAP) printf("the heap is damaged\n");
        else if (code == WRONG) printf("wrong bytes\n");
        else if (code == AFTER) printf("the next call, with memory, fails\n");
        else if (code == HANG) printf("not done in 60 s (%.1f s of processor)\n", cpu);
        else printf("the process ended with %lx\n", code);
      }
    }
    if (fitted == fitted0 || fitted - fitted0 == calls - calls0) {
      bad++;
      printf("FAIL: %s, %s, %d threads: %d of %d had enough memory: the limits test nothing\n",
             file, back ? "decompress" : "compress", threads, fitted - fitted0, calls - calls0);
    }
  }
  printf("low memory, %s: %s, %d threads: %d calls, %d had enough, %d run again, %d failures\n",
         pza1 ? "plugin" : "libpza", file, threads, calls, fitted, again, bad);
  return bad > 0;
}
