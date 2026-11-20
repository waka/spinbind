/* スレッドを使うコアの .so を、C# と同じく実行時に dlopen で読み込んで呼ぶ。
   起動時にリンクした .so と違い、dlopen した .so は initial-exec の TLS に
   ランタイムのスレッドローカル状態（1 スレッドあたり約 600 KB）を置けない */
#include "thr.h"
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

typedef int32_t (*get_fn)(int64_t *, spb_error *);
typedef int32_t (*add_fn)(int64_t, int64_t, int64_t *, spb_error *);
typedef int32_t (*new_fn)(void **, spb_error *);
typedef int32_t (*churn_fn)(int64_t, void *, int64_t *, spb_error *);
typedef void (*release_fn)(void *);

static void *sym(void *h, const char *name) {
  void *p = dlsym(h, name);
  if (!p) { fprintf(stderr, "dlsym %s: %s\n", name, dlerror()); exit(1); }
  return p;
}

int main(int argc, char **argv) {
  if (argc < 2) { fprintf(stderr, "usage: %s libthr.so\n", argv[0]); return 2; }
  void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!h) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 1; }
  add_fn add = (add_fn)sym(h, "spb_thr_thr_add");
  new_fn tally_new = (new_fn)sym(h, "spb_thr_tally_new");
  churn_fn churn = (churn_fn)sym(h, "spb_thr_thr_churn");
  get_fn churned = (get_fn)sym(h, "spb_thr_thr_churned");
  get_fn gc_count = (get_fn)sym(h, "spb_thr_thr_gc_count");
  release_fn release = (release_fn)sym(h, "spb_thr_release");

  spb_error e;
  int64_t r;
  void *tally;
  if (add(40, 2, &r, &e)) return 1;
  printf("dlopen add %lld\n", (long long)r);
  if (tally_new(&tally, &e) || churn(100000, tally, &r, &e)) return 1;
  struct timespec ts = { 0, 5000000 };
  for (int i = 0; i < 12000; i++) {
    if (churned(&r, &e)) return 1;
    if (r >= 100000) break;
    nanosleep(&ts, NULL);
  }
  printf("dlopen churned %lld\n", (long long)r);
  if (gc_count(&r, &e)) return 1;
  printf("dlopen gc ran: %s\n", r > 0 ? "yes" : "no");
  release(tally);
  return 0;
}
