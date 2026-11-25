/* Loads the threaded core's .so at runtime with dlopen, as C# does, and calls it.
   Unlike a .so linked at startup, a dlopen'ed .so cannot keep the runtime's thread-local state
   (about 600 KB per thread) in initial-exec TLS. Also checks that dlclose does not unload it
   (-z nodelete) and that a call in a forked child fails with ThreadError instead of hanging */
#include "thr.h"
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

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

  /* dlclose does not unload it: the Thread started in init (ticker) keeps running, and calls still work */
  get_fn ticks = (get_fn)sym(h, "spb_thr_thr_ticks");
  dlclose(h);
  if (!dlopen(argv[1], RTLD_NOW | RTLD_LOCAL | RTLD_NOLOAD)) { fprintf(stderr, "unloaded by dlclose\n"); return 1; }
  int64_t t0, t1;
  if (ticks(&t0, &e)) return 1;
  struct timespec nap = { 0, 100000000 };
  nanosleep(&nap, NULL);
  if (ticks(&t1, &e)) return 1;
  printf("after dlclose: ticker advances: %s\n", t1 > t0 ? "yes" : "no");

  /* A call in a forked child returns ThreadError instead of hanging */
  fflush(stdout);
  pid_t pid = fork();
  if (pid == 0) {
    int32_t rc = add(1, 2, &r, &e);
    printf("forked child: rc=%d %.*s\n", (int)rc, rc ? (int)e.cls.len : 0, rc ? (const char *)e.cls.ptr : "");
    fflush(stdout);
    _exit(0);
  }
  int st;
  waitpid(pid, &st, 0);
  if (add(1, 2, &r, &e)) return 1;
  printf("parent after fork: %lld\n", (long long)r);
  return 0;
}
