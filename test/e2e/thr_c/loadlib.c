/* Loads the threaded core's DLL at runtime with LoadLibrary, as C# does, and calls it (Windows).
   Checks that FreeLibrary does not unload the DLL; otherwise the Thread started in init would
   crash running freed code. Two things keep it loaded: the shim pins it with GetModuleHandleExW
   on the first call, and UCRT's _beginthreadex (used by winpthread) holds a reference to the
   module of each running thread's function. This test cannot tell which one is in effect. */
#include "thr.h"
#include <stdio.h>
#include <windows.h>

typedef int32_t (*get_fn)(int64_t *, spb_error *);
typedef int32_t (*add_fn)(int64_t, int64_t, int64_t *, spb_error *);

static FARPROC sym(HMODULE h, const char *name) {
  FARPROC p = GetProcAddress(h, name);
  if (!p) { fprintf(stderr, "GetProcAddress %s: %lu\n", name, GetLastError()); ExitProcess(1); }
  return p;
}

int main(void) {
  HMODULE h = LoadLibraryA("thr.dll");
  if (!h) { fprintf(stderr, "LoadLibrary: %lu\n", GetLastError()); return 1; }
  add_fn add = (add_fn)sym(h, "spb_thr_thr_add");
  get_fn ticks = (get_fn)sym(h, "spb_thr_thr_ticks");

  spb_error e;
  int64_t r, t0, t1;
  if (add(40, 2, &r, &e)) return 1;
  printf("loadlib add %lld\n", (long long)r);

  /* The module stays even after FreeLibrary drops the refcount to 0 */
  for (int i = 0; i < 4 && FreeLibrary(h); i++) {}
  printf("after FreeLibrary: loaded: %s\n", GetModuleHandleA("thr.dll") ? "yes" : "no");

  /* The Thread started in init (ticker) keeps running, and calls still work */
  if (ticks(&t0, &e)) return 1;
  Sleep(100);
  if (ticks(&t1, &e)) return 1;
  printf("after FreeLibrary: ticker advances: %s\n", t1 > t0 ? "yes" : "no");
  if (add(1, 2, &r, &e)) return 1;
  printf("after FreeLibrary: add %lld\n", (long long)r);
  return 0;
}
