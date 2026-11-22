/* スレッドを使うコアで、保存して後で呼ぶ Proc を C から通す e2e テスト（test/e2e/cbt_core）。
   - ホストの呼び出しの中で呼ばれた Proc は、呼び出したスレッドで動く
   - コアの Thread から呼ばれた Proc は、その Thread（ホストのどのスレッドでもない）で動き、中からコアを呼べる
   - コアが Proc を手放すと、解放の関数が 1 回ずつ呼ばれる */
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
  /* 中からコアを呼ぶ（コアの Thread の上からでも、ふつうの呼び出しになる） */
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

  /* ホストの呼び出しの中: 呼び出したスレッド（main）で動く */
  check(spb_cbt_cbt_emit(1, &n, &err), &err);
  printf("emit: a main %d other %d, b main %d other %d\n", a.on_main, a.off_main, b.on_main, b.off_main);

  /* コアの Thread から: その Thread で動く。終わるまで待つ */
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
  /* 解放はファイナライザから届く（次の safepoint）。もう一度呼んで safepoint を通す */
  check(spb_cbt_cbt_add(0, 0, &n, &err), &err);
  printf("released %d\n", __atomic_load_n(&released, __ATOMIC_SEQ_CST));
  return 0;
}
