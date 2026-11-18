/* spinbind が生成した C ABI を直接呼ぶ動作確認用ホスト。
   共有ライブラリ版と静的ライブラリ版の両方をこのプログラムで確認する。 */
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include "hoge_core.h"

static void show_err(spb_error *e) {
  printf("raised %s: %s\n", (char *)e->cls.ptr, (char *)e->msg.ptr);
  spb_hoge_core_error_free(e);
}

/* 別スレッドから大量に呼ぶ（mutex での直列化と GC を確認する） */
static void *worker(void *arg) {
  intptr_t id = (intptr_t)arg;
  for (int i = 0; i < 2000; i++) {
    char buf[64];
    int n = snprintf(buf, sizeof buf, "w%ld-%d", (long)id, i);
    spb_bytes out; spb_error err;
    if (spb_hoge_core_hoge_greet((const uint8_t *)buf, (size_t)n, &out, &err) != 0) { show_err(&err); return (void *)1; }
    char want[96];
    snprintf(want, sizeof want, "Hello, %s!", buf);
    if (strcmp((char *)out.ptr, want) != 0) { printf("mismatch: %s\n", (char *)out.ptr); return (void *)1; }
    spb_hoge_core_free(out.ptr);
  }
  return 0;
}

int main(void) {
  spb_error err;
  int64_t i64; uint8_t nil, b; double f;
  spb_bytes s; spb_list l, keys, vals;

  if (spb_hoge_core_hoge_add(40, 2, &i64, &err) == 0) printf("add: %lld\n", (long long)i64);

  /* 埋め込み NUL を含む文字列も長さ付きで往復する */
  const char nm[] = "Wo\0rld";
  if (spb_hoge_core_hoge_greet((const uint8_t *)nm, 6, &s, &err) == 0) {
    printf("greet: len=%zu ", s.len);
    fwrite(s.ptr, 1, s.len, stdout);
    printf(" (NUL at %zu)\n", (size_t)(memchr(s.ptr, 0, s.len) ? (uint8_t *)memchr(s.ptr, 0, s.len) - s.ptr : 0));
    spb_hoge_core_free(s.ptr);
  }

  int64_t list[] = {5, 7, 9};
  spb_hoge_core_hoge_find_index(list, 3, 9, &i64, &nil, &err);
  printf("find_index(9): %s%lld\n", nil ? "nil " : "", (long long)i64);
  spb_hoge_core_hoge_find_index(list, 3, 4, &i64, &nil, &err);
  printf("find_index(4): %s\n", nil ? "nil" : "value");

  spb_hoge_core_hoge_half(7, 0, &f, &nil, &err);
  printf("half(7): %g nil=%d\n", f, nil);
  spb_hoge_core_hoge_half(0, 1, &f, &nil, &err);
  printf("half(nil): nil=%d\n", nil);

  spb_hoge_core_hoge_positive_p(-3, &b, &err);
  printf("positive?(-3): %d\n", b);

  const uint8_t *words[] = {(const uint8_t *)"a", (const uint8_t *)"bcd", (const uint8_t *)""};
  size_t lens[] = {1, 3, 0};
  if (spb_hoge_core_hoge_lengths(words, lens, 3, &l, &err) == 0) {
    printf("lengths:");
    for (size_t k = 0; k < l.len; k++) printf(" %lld", (long long)((int64_t *)l.ptr)[k]);
    printf("\n");
    spb_hoge_core_free(l.ptr);
  }

  double xs[] = {0.5, 1.25, 2};
  spb_hoge_core_hoge_sum(xs, 3, &f, &err);
  printf("sum: %g\n", f);
  spb_hoge_core_hoge_sum(NULL, 0, &f, &err);
  printf("sum(empty): %g\n", f);

  const char *text = "b a b c b";
  if (spb_hoge_core_hoge_word_count((const uint8_t *)text, strlen(text), &keys, &vals, &err) == 0) {
    printf("word_count:");
    spb_bytes *ks = (spb_bytes *)keys.ptr;
    for (size_t k = 0; k < keys.len; k++) printf(" %s=%lld", (char *)ks[k].ptr, (long long)((int64_t *)vals.ptr)[k]);
    printf("\n");
    spb_hoge_core_free(keys.ptr);
    spb_hoge_core_free(vals.ptr);
  }

  if (spb_hoge_core_hoge_check(0, &i64, &err) != 0) show_err(&err);
  if (spb_hoge_core_hoge_check(5, &i64, &err) == 0) printf("check(5): %lld\n", (long long)i64);

  pthread_t th[4];
  for (intptr_t t = 0; t < 4; t++) pthread_create(&th[t], NULL, worker, (void *)t);
  int bad = 0;
  for (int t = 0; t < 4; t++) { void *r; pthread_join(th[t], &r); bad |= r != 0; }
  printf("threads: %s\n", bad ? "NG" : "ok");
  return bad;
}
