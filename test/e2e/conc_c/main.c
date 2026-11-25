/* e2e test for concurrent (host calls run in parallel) from C (test/e2e/conc_core).
   Timings vary by machine, so stdout gets only verdicts (actual times go to stderr) */
#include "conc.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static double now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static void sleep_ms(int ms) {
  struct timespec t = { ms / 1000, (long)(ms % 1000) * 1000000 };
  nanosleep(&t, NULL);
}

static int64_t add(int64_t a, int64_t b) {
  int64_t out = 0;
  spb_error err;
  if (spb_conc_conc_add(a, b, &out, &err)) { spb_conc_error_free(&err); return -1; }
  return out;
}

/* ---- 1. Other calls finish during a slow call (and exceptions do not get mixed up) ---- */
static double slow_done, fast_done[3];
static int fast_bad[3];

static void *slow(void *a) {
  (void)a;
  int64_t out;
  spb_error err;
  spb_conc_conc_work(1500, &out, &err);
  slow_done = now_ms();
  return NULL;
}

static void *fast(void *a) {
  intptr_t id = (intptr_t)a;
  int bad = 0;
  for (int i = 0; i < 100; i++) {
    if (add(id, i) != id + i) bad++;
    int64_t x = id * 1000 + i, out = 0;
    spb_error err;
    int32_t rc = spb_conc_conc_boom(x, &out, &err);
    if (x & 1) {
      char want[64];
      snprintf(want, sizeof want, "boom %lld", (long long)x);
      if (rc != 1 || err.msg.len != strlen(want) || memcmp(err.msg.ptr, want, err.msg.len) != 0 ||
          err.cls.len != 13 || memcmp(err.cls.ptr, "ArgumentError", 13) != 0) bad++;
      if (rc) spb_conc_error_free(&err);
    } else if (rc != 0 || out != x) {
      bad++;
    }
  }
  fast_done[id - 1] = now_ms();
  fast_bad[id - 1] = bad;
  return NULL;
}

/* ---- 2. Concurrent slow calls overlap ---- */
static void *burst(void *a) {
  (void)a;
  int64_t out;
  spb_error err;
  spb_conc_conc_work(200, &out, &err);
  return NULL;
}

/* ---- 3. Blocks run on the calling thread and can call the core ---- */
typedef struct { pthread_t me; int wrong; } blkctx;

static int32_t square_plus(void *ctx, int64_t a0, int64_t *out, spb_error *err) {
  (void)err;
  blkctx *c = (blkctx *)ctx;
  if (!pthread_equal(pthread_self(), c->me)) c->wrong++;
  *out = add(a0 * a0, 0);   /* call the core from the block */
  return 0;
}

static int blk_bad;
static pthread_mutex_t blk_lock = PTHREAD_MUTEX_INITIALIZER;
static void *blocks(void *a) {
  (void)a;
  for (int k = 0; k < 20; k++) {
    blkctx c = { pthread_self(), 0 };
    int64_t out = 0;
    spb_error err;
    int32_t rc = spb_conc_conc_map_sum(10, square_plus, &c, &out, &err);
    if (rc || out != 285 || c.wrong) {
      pthread_mutex_lock(&blk_lock);
      blk_bad++;
      pthread_mutex_unlock(&blk_lock);
    }
  }
  return NULL;
}

/* ---- 4. Other calls make progress while a call waits between blocks ---- */
static int each_calls;
static int32_t count_each(void *ctx, int64_t a0, spb_error *err) {
  (void)ctx; (void)a0; (void)err;
  each_calls++;
  return 0;
}

static double each_done;
static void *slow_each(void *a) {
  (void)a;
  int64_t out;
  spb_error err;
  spb_conc_conc_slow_each(5, 40, count_each, NULL, &out, &err);
  each_done = now_ms();
  return NULL;
}

/* ---- 5. Shared object ---- */
static void *counter;
static void *bump(void *a) {
  (void)a;
  for (int i = 0; i < 1000; i++) {
    int64_t out;
    spb_error err;
    spb_conc_counter_add(counter, 1, &out, &err);
  }
  return NULL;
}

/* ---- 7. Create, use and release objects concurrently (handle-table retain / release races with core GC) ---- */
static int churn_bad;
static pthread_mutex_t churn_lock = PTHREAD_MUTEX_INITIALIZER;
static void *churn(void *a) {
  (void)a;
  int bad = 0;
  void *keep = NULL;
  spb_error err;
  spb_conc_counter_new(&keep, &err);
  for (int i = 0; i < 3000; i++) {
    void *c = NULL;
    int64_t out = 0;
    if (spb_conc_counter_new(&c, &err)) { spb_conc_error_free(&err); bad++; continue; }
    spb_conc_retain(c);
    if (spb_conc_counter_add(c, i, &out, &err) || out != i) bad++;
    spb_conc_release(c);
    spb_conc_release(c);
    spb_conc_counter_add(keep, 1, &out, &err);
  }
  int64_t out = 0;
  if (spb_conc_counter_value(keep, &out, &err) || out != 3000) bad++;
  spb_conc_release(keep);
  pthread_mutex_lock(&churn_lock);
  churn_bad += bad;
  pthread_mutex_unlock(&churn_lock);
  return NULL;
}

/* ---- 6. Procs: within a call they run on the calling thread; from a core Thread, on some other thread ---- */
static pthread_t main_thread;
static int on_main, off_main;
static int64_t got_sum;
static pthread_mutex_t cb_lock = PTHREAD_MUTEX_INITIALIZER;
static int32_t handler(void *ctx, int64_t a0, spb_error *err) {
  (void)ctx; (void)err;
  pthread_mutex_lock(&cb_lock);
  if (pthread_equal(pthread_self(), main_thread)) on_main++; else off_main++;
  got_sum += add(a0, 0);   /* call the core from inside */
  pthread_mutex_unlock(&cb_lock);
  return 0;
}
static void release(void *ctx) { (void)ctx; }

int main(void) {
  main_thread = pthread_self();
  int64_t out;
  spb_error err;
  /* First call (starts init and the pool) */
  printf("add: %lld\n", (long long)add(40, 2));

  /* 1 */
  double t0 = now_ms();
  pthread_t ts[16];
  pthread_create(&ts[0], NULL, slow, NULL);
  sleep_ms(20);
  for (intptr_t i = 1; i <= 3; i++) pthread_create(&ts[i], NULL, fast, (void *)i);
  for (int i = 0; i < 4; i++) pthread_join(ts[i], NULL);
  int before = fast_done[0] < slow_done && fast_done[1] < slow_done && fast_done[2] < slow_done;
  fprintf(stderr, "slow %.0f ms, fast %.0f / %.0f / %.0f ms\n", slow_done - t0, fast_done[0] - t0, fast_done[1] - t0, fast_done[2] - t0);
  printf("fast calls finished during the slow one: %s, mismatches %d\n", before ? "yes" : "no", fast_bad[0] + fast_bad[1] + fast_bad[2]);

  /* 2 */
  t0 = now_ms();
  for (int i = 0; i < 16; i++) pthread_create(&ts[i], NULL, burst, NULL);
  for (int i = 0; i < 16; i++) pthread_join(ts[i], NULL);
  double el = now_ms() - t0;
  fprintf(stderr, "16 x work(200): %.0f ms\n", el);
  /* Serially 16 x 200 ms takes at least 3.2 s (load cannot make it shorter), so less means overlap */
  printf("16 slow calls overlapped: %s\n", el < 3000 ? "yes" : "no");

  /* 3 */
  for (int i = 0; i < 4; i++) pthread_create(&ts[i], NULL, blocks, NULL);
  for (int i = 0; i < 4; i++) pthread_join(ts[i], NULL);
  printf("blocks on the calling threads with nested calls: %s\n", blk_bad == 0 ? "ok" : "NG");

  /* 4 */
  t0 = now_ms();
  pthread_create(&ts[0], NULL, slow_each, NULL);
  sleep_ms(20);
  int adds = 0;
  for (int i = 0; i < 1000; i++) if (add(i, 1) == i + 1) adds++;
  double adds_done = now_ms();
  pthread_join(ts[0], NULL);
  fprintf(stderr, "slow_each %.0f ms, 1000 adds %.0f ms\n", each_done - t0, adds_done - t0);
  printf("calls during a slow call with a block: %d ok, block ran %d times, finished first: %s\n", adds, each_calls, adds_done < each_done ? "yes" : "no");

  /* 5 */
  spb_conc_counter_new(&counter, &err);
  for (int i = 0; i < 4; i++) pthread_create(&ts[i], NULL, bump, NULL);
  for (int i = 0; i < 4; i++) pthread_join(ts[i], NULL);
  spb_conc_counter_value(counter, &out, &err);
  printf("shared counter: %lld\n", (long long)out);
  spb_conc_release(counter);

  /* 7 */
  for (int i = 0; i < 8; i++) pthread_create(&ts[i], NULL, churn, NULL);
  for (int i = 0; i < 8; i++) pthread_join(ts[i], NULL);
  printf("objects created and released on 8 threads: %s\n", churn_bad == 0 ? "ok" : "NG");

  /* 6 */
  spb_conc_conc_on(handler, NULL, release, &out, &err);
  spb_conc_conc_emit(5, &out, &err);
  spb_conc_conc_emit_later(30, 7, &out, &err);
  for (int i = 0; i < 2000; i++) {
    spb_conc_conc_fired(&out, &err);
    if (out >= 1) break;
    sleep_ms(1);
  }
  pthread_mutex_lock(&cb_lock);
  printf("procs: on the calling thread %d, from a core thread %d, sum %lld\n", on_main, off_main, (long long)got_sum);
  pthread_mutex_unlock(&cb_lock);

  /* Per-call time of back-to-back calls from one thread (stderr only), with the pool grown and after it shrinks */
  int n = 20000;
  t0 = now_ms();
  for (int i = 0; i < n; i++) add(i, 1);
  fprintf(stderr, "sequential: %.2f us/call\n", (now_ms() - t0) * 1000 / n);
  sleep_ms(1500);
  t0 = now_ms();
  for (int i = 0; i < n; i++) add(i, 1);
  fprintf(stderr, "sequential after idle: %.2f us/call\n", (now_ms() - t0) * 1000 / n);
  return 0;
}
