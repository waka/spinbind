/* スレッドを使うコアの DLL を、C# と同じく実行時に LoadLibrary で読み込んで呼ぶ（Windows 用）。
   FreeLibrary しても DLL が外れないことを確かめる。外れると、init で起こした Thread が
   解放されたコードの上で動いて落ちる。
   外れない理由は 2 つ重なっている: shim が初回の呼び出しで GetModuleHandleExW の PIN をかけることと、
   UCRT の _beginthreadex（winpthread が使う）が、動いているスレッドの関数があるモジュールの参照を
   持ち続けること。このテストではどちらが効いているかは区別できない（PIN を外しても通る） */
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

  /* 参照数が 0 になるまで FreeLibrary しても、モジュールは残る */
  for (int i = 0; i < 4 && FreeLibrary(h); i++) {}
  printf("after FreeLibrary: loaded: %s\n", GetModuleHandleA("thr.dll") ? "yes" : "no");

  /* init で起こした Thread（ticker）は動き続け、関数も呼べる */
  if (ticks(&t0, &e)) return 1;
  Sleep(100);
  if (ticks(&t1, &e)) return 1;
  printf("after FreeLibrary: ticker advances: %s\n", t1 > t0 ? "yes" : "no");
  if (add(1, 2, &r, &e)) return 1;
  printf("after FreeLibrary: add %lld\n", (long long)r);
  return 0;
}
