/* スレッドを使うコア（test/e2e/thr_core）を C から呼ぶ。
   - 複数のホストスレッドから同時に呼べる
   - 裏の Thread が割り当てを繰り返して GC を起こしている間も、呼び出しが止まらない
   - 呼び出しから戻った後も Thread が動き続ける（init で起こした Thread も） */
#include "thr.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define HOSTS 4
#define CALLS 20000
#define CHURN 300000

static void *tally;

static void die(const char *what, spb_error *e) {
  fprintf(stderr, "%s failed: %.*s: %.*s\n", what, (int)e->cls.len, (const char *)e->cls.ptr,
          (int)e->msg.len, (const char *)e->msg.ptr);
  exit(1);
}

static int64_t now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void nap_ms(long ms) {
  struct timespec ts = { ms / 1000, (ms % 1000) * 1000000L };
  nanosleep(&ts, NULL);
}

static int64_t get(int32_t (*f)(int64_t *, spb_error *), const char *what) {
  int64_t v;
  spb_error e;
  if (f(&v, &e)) die(what, &e);
  return v;
}

static void *host(void *arg) {
  int64_t id = (int64_t)(intptr_t)arg;
  spb_error e;
  for (int64_t i = 0; i < CALLS; i++) {
    int64_t r;
    if (spb_thr_thr_add(i, id, &r, &e)) die("add", &e);
    if (r != i + id) { fprintf(stderr, "add(%lld, %lld) = %lld\n", (long long)i, (long long)id, (long long)r); exit(1); }
    if (i % 100 == 0) {
      /* 共有オブジェクトのハンドルを増やして使い、手放す */
      spb_thr_retain(tally);
      if (spb_thr_tally_bump(tally, 1, &r, &e)) die("bump", &e);
      spb_thr_release(tally);
    }
  }
  return NULL;
}

int main(void) {
  spb_error e;
  int64_t r;
  if (spb_thr_tally_new(&tally, &e)) die("Tally.new", &e);

  /* 裏の Thread を起こしてすぐ戻る */
  if (spb_thr_thr_churn(CHURN, tally, &r, &e)) die("churn", &e);
  printf("churn returned %lld\n", (long long)r);

  pthread_t th[HOSTS];
  for (int i = 0; i < HOSTS; i++) pthread_create(&th[i], NULL, host, (void *)(intptr_t)(i * 1000000));
  for (int i = 0; i < HOSTS; i++) pthread_join(th[i], NULL);
  printf("hosts: %d threads x %d calls ok\n", HOSTS, CALLS);

  /* 呼び出しから戻った後も Thread が動き続け、いずれ終わる */
  int64_t deadline = now_ms() + 60000;
  while (get(spb_thr_thr_churned, "churned") < CHURN) {
    if (now_ms() > deadline) { fprintf(stderr, "churn did not finish\n"); return 1; }
    nap_ms(5);
  }
  printf("churned %lld\n", (long long)get(spb_thr_thr_churned, "churned"));
  if (spb_thr_tally_value(tally, &r, &e)) die("value", &e);
  printf("tally %lld\n", (long long)r);
  printf("gc ran: %s\n", get(spb_thr_thr_gc_count, "gc_count") > 0 ? "yes" : "no");

  /* init で起こした Thread は、呼び出しが無い間も動いている */
  int64_t t0 = get(spb_thr_thr_ticks, "ticks");
  nap_ms(100);
  int64_t t1 = get(spb_thr_thr_ticks, "ticks");
  printf("ticker advances: %s\n", t1 > t0 ? "yes" : "no");

  /* 例外はそのまま返る */
  spb_bytes s;
  if (spb_thr_thr_fail((const uint8_t *)"boom", 4, &s, &e) == 1) {
    printf("fail: %s: %s\n", (const char *)e.cls.ptr, (const char *)e.msg.ptr);
    spb_thr_error_free(&e);
  }

  spb_thr_release(tally);
  /* 手放したハンドルは使えない */
  if (spb_thr_tally_value(tally, &r, &e) == 1) {
    printf("released: %s\n", (const char *)e.cls.ptr);
    spb_thr_error_free(&e);
  }
  return 0;
}
