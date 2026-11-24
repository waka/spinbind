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

/* ---- タスク管理: クラスとオブジェクト、ブロック、保存して後で呼ぶ Proc、例外 ---- */

/* 項目の title を出す（item は借りたハンドルでもよい） */
static void print_title(void *item) {
  spb_bytes t;
  spb_error e;
  if (spb_hoge_core_todo_item_title(item, &t, &e) != 0) { show_err(&e); return; }
  fwrite(t.ptr, 1, t.len, stdout);
  spb_hoge_core_free(t.ptr);
}

/* on_change に渡す Proc（(String, TodoItem) -> void）。item は呼び出しの間だけ借りたハンドル。
   コアが保存して、add と complete のたびに呼ぶ */
static int32_t on_change(void *ctx, const uint8_t *event, size_t event_len, void *item, spb_error *err) {
  (void)ctx; (void)err;
  printf("change: %.*s ", (int)event_len, (const char *)event);
  print_title(item);
  printf("\n");
  return 0;
}

/* each_pending に渡すブロック（(TodoItem) -> void）。ctx で数を数える */
static int32_t print_pending(void *ctx, void *item, spb_error *err) {
  int64_t id;
  if (spb_hoge_core_todo_item_id(item, &id, err) != 0) return 1;   /* 中の呼び出しの例外を、そのままブロックの例外にする */
  printf("pending: #%lld ", (long long)id);
  print_title(item);
  printf("\n");
  (*(int *)ctx)++;
  return 0;
}

static void todo_demo(void) {
  spb_error err;
  void *list, *milk = NULL, *item;
  if (spb_hoge_core_todo_list_new((const uint8_t *)"home", 4, &list, &err) != 0) { show_err(&err); return; }
  /* 解放の関数は NULL（ctx に手放すものが無い） */
  if (spb_hoge_core_todo_list_on_change(list, on_change, NULL, NULL, &err) != 0) show_err(&err);
  const char *titles[] = { "milk", "bread", "eggs" };
  for (int i = 0; i < 3; i++) {
    if (spb_hoge_core_todo_list_add(list, (const uint8_t *)titles[i], strlen(titles[i]), &item, &err) != 0) { show_err(&err); continue; }
    /* 戻り値のハンドルは参照を 1 つ持つ。使わないものはすぐ手放す */
    if (i == 0) milk = item; else spb_hoge_core_release(item);
  }
  int64_t id;
  if (spb_hoge_core_todo_item_id(milk, &id, &err) == 0 &&
      spb_hoge_core_todo_list_complete(list, id, &item, &err) == 0) spb_hoge_core_release(item);

  int seen = 0;
  int64_t n;
  if (spb_hoge_core_todo_list_each_pending(list, print_pending, &seen, &n, &err) == 0) {
    printf("pending count: %lld\n", (long long)n);
    if (seen != n) printf("mismatch: the block ran %d times\n", seen);
  }

  /* 同じ Ruby オブジェクトなので、complete の結果が milk からも見える */
  uint8_t done;
  if (spb_hoge_core_todo_item_done_p(milk, &done, &err) == 0) printf("milk done?: %s\n", done ? "true" : "false");

  if (spb_hoge_core_todo_list_complete(list, 99, &item, &err) != 0) { printf("complete(99) "); show_err(&err); }

  spb_list items;
  if (spb_hoge_core_todo_list_tasks(list, &items, &err) == 0) {
    void **hs = (void **)items.ptr;
    printf("tasks: ");
    for (size_t k = 0; k < items.len; k++) {
      if (k > 0) printf(", ");
      print_title(hs[k]);
      spb_hoge_core_release(hs[k]);
    }
    printf("\n");
    spb_hoge_core_free(items.ptr);
  }
  spb_hoge_core_release(milk);
  spb_hoge_core_release(list);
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

  todo_demo();

  pthread_t th[4];
  for (intptr_t t = 0; t < 4; t++) pthread_create(&th[t], NULL, worker, (void *)t);
  int bad = 0;
  for (int t = 0; t < 4; t++) { void *r; pthread_join(th[t], &r); bad |= r != 0; }
  printf("threads: %s\n", bad ? "NG" : "ok");
  return bad;
}
