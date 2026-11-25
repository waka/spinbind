/* e2e test for stored Procs in a threaded core from C (test/e2e/cbt_core).
   - Called within a host call, a Proc runs on the calling thread
   - Called from a core Thread, it runs on that Thread (not a host thread) and can call the core
   - When the core releases a Proc, its free function is called exactly once */
#include "cbt.h"
#include <pthread.h>
#include <stdio.h>
#include <time.h>

static pthread_t main_thread;
static int released;

typedef struct { const char *name; int on_main; int off_main; int64_t sum; } handler;

static void on_release(void *ctx) {
  (void)ctx;
  __atomic_add_fetch(&released, 1, __ATOMIC_SEQ_CST);
}

static int32_t on_event(void *ctx, int64_t x, spb_error *e) {
  handler *h = ctx;
  int64_t r;
  if (pthread_equal(pthread_self(), main_thread)) h->on_main++;
  else h->off_main++;
  /* Calling the core from here is an ordinary call, even on a core Thread */
  if (spb_cbt_cbt_add(x, 100, &r, e)) return 1;
  __atomic_add_fetch(&h->sum, r, __ATOMIC_SEQ_CST);
  return 0;
}

static void check(int32_t rc, spb_error *e) {
  if (!rc) return;
  printf("raised %.*s: %.*s\n", (int)e->cls.len, (const char *)e->cls.ptr, (int)e->msg.len, (const char *)e->msg.ptr);
  spb_cbt_error_free(e);
}

int main(void) {
  spb_error err = { { 0, 0 }, { 0, 0 } };
  handler a = { "a", 0, 0, 0 }, b = { "b", 0, 0, 0 };
  int64_t n;
  main_thread = pthread_self();
  check(spb_cbt_cbt_on(on_event, &a, on_release, &n, &err), &err);
  check(spb_cbt_cbt_on(on_event, &b, on_release, &n, &err), &err);
  printf("handlers %lld\n", (long long)n);

  /* Within a host call: runs on the calling thread (main) */
  check(spb_cbt_cbt_emit(1, &n, &err), &err);
  printf("emit: a main %d other %d, b main %d other %d\n", a.on_main, a.off_main, b.on_main, b.off_main);

  /* From a core Thread: runs on that Thread. Wait for it to finish */
  for (int i = 0; i < 5; i++) check(spb_cbt_cbt_emit_async(10, &n, &err), &err);
  int64_t done = 0;
  for (int i = 0; i < 20000 && done < 5; i++) {
    struct timespec ts = { 0, 1000000 };
    nanosleep(&ts, NULL);
    check(spb_cbt_cbt_finished(&done, &err), &err);
  }
  printf("emit_async: finished %lld, a main %d other %d, b main %d other %d\n", (long long)done, a.on_main, a.off_main, b.on_main, b.off_main);
  printf("sums %lld %lld\n", (long long)a.sum, (long long)b.sum);

  check(spb_cbt_cbt_clear(&n, &err), &err);
  /* The release arrives from a finalizer (at the next safepoint); call again to pass one */
  check(spb_cbt_cbt_add(0, 0, &n, &err), &err);
  printf("released %d\n", __atomic_load_n(&released, __ATOMIC_SEQ_CST));
  return 0;
}
