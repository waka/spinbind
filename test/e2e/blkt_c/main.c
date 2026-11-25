/* e2e test for blocks in a threaded core from C (test/e2e/blkt_core).
   - The block's host function runs on the calling thread (the dispatch thread hands the request back)
   - A block can call the core, and can pass another block (nesting)
   - Several host threads can pass blocks at the same time */
#include "blkt.h"
#include <pthread.h>
#include <stdio.h>
#include <time.h>

typedef struct { pthread_t caller; int wrong_thread; int64_t base; int nest; int64_t inner; } st;

static int32_t on_inner(void *ctx, int64_t i, int64_t *out, spb_error *e) {
  st *s = ctx;
  (void)e;
  if (!pthread_equal(pthread_self(), s->caller)) s->wrong_thread = 1;
  s->inner += i;
  *out = i;
  return 0;
}

static int32_t on_i(void *ctx, int64_t i, int64_t *out, spb_error *e) {
  st *s = ctx;
  if (!pthread_equal(pthread_self(), s->caller)) s->wrong_thread = 1;
  /* Nesting: call the core with a block from inside a block */
  if (s->nest) {
    int64_t r;
    if (spb_blkt_blkt_each_n(3, on_inner, s, &r, e)) return 1;
  }
  /* Reentrancy: call the core from inside a block */
  return spb_blkt_blkt_add(s->base, i, out, e);
}

static void *host(void *arg) {
  int64_t base = (int64_t)(intptr_t)arg;
  spb_error e;
  for (int k = 0; k < 200; k++) {
    st s = { pthread_self(), 0, base, k % 2, 0 };
    int64_t r;
    if (spb_blkt_blkt_each_n(4, on_i, &s, &r, &e)) return (void *)1;
    if (r != base * 4 + 6 || s.wrong_thread || s.inner != (k % 2) * 4 * 3) return (void *)2;
  }
  return NULL;
}

/* While a block waits, the core Thread keeps running and triggering GC (the dispatch thread waits outside the world) */
typedef struct { int64_t before, after, gc_before, gc_after; } churn_st;
static int32_t on_wait(void *ctx, int64_t i, int64_t *out, spb_error *e) {
  churn_st *c = ctx;
  (void)i;
  if (spb_blkt_blkt_churned(&c->before, e) || spb_blkt_blkt_gc_count(&c->gc_before, e)) return 1;
  struct timespec ts = { 0, 300000000 };
  nanosleep(&ts, NULL);
  if (spb_blkt_blkt_churned(&c->after, e) || spb_blkt_blkt_gc_count(&c->gc_after, e)) return 1;
  *out = 0;
  return 0;
}

int main(void) {
  spb_error e;
  st s = { pthread_self(), 0, 100, 1, 0 };
  int64_t r;
  if (spb_blkt_blkt_each_n(3, on_i, &s, &r, &e)) { printf("raised %.*s\n", (int)e.msg.len, (const char *)e.msg.ptr); return 1; }
  printf("each_n: %lld, inner %lld, block ran on the calling thread: %s\n", (long long)r, (long long)s.inner, s.wrong_thread ? "no" : "yes");
  pthread_t th[4];
  for (intptr_t t = 0; t < 4; t++) pthread_create(&th[t], NULL, host, (void *)(t * 1000));
  int bad = 0;
  for (int t = 0; t < 4; t++) { void *rv; pthread_join(th[t], &rv); bad |= rv != NULL; }
  printf("hosts: %s\n", bad ? "NG" : "ok");

  churn_st c = { 0, 0, 0, 0 };
  if (spb_blkt_blkt_churn(2000000, &r, &e)) return 1;
  struct timespec ts = { 0, 20000000 };
  nanosleep(&ts, NULL);
  if (spb_blkt_blkt_each_n(1, on_wait, &c, &r, &e)) return 1;
  printf("churn progressed during the block: %s, gc ran: %s\n", c.after - c.before > 100000 ? "yes" : "no",
         c.gc_after > c.gc_before ? "yes" : "no");
  fprintf(stderr, "churned %lld -> %lld, gc %lld -> %lld\n", (long long)c.before, (long long)c.after, (long long)c.gc_before, (long long)c.gc_after);
  return bad;
}
