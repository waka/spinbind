/* 保存して後で呼ぶ Proc を C から通す e2e テスト（test/e2e/cb_core）。
   Proc はホストの関数（関数ポインタ）・状態（void *）・状態を解放する関数の 3 つで渡す。
   - コアが保存した Proc を、後の呼び出しの中から呼ぶ（値の受け渡し、戻り値、オブジェクト）
   - Proc の中からコアを呼ぶ（再入）
   - Proc が返した例外は、Proc を呼んだ呼び出しの Ruby の例外になる
   - コアが Proc を手放すと（GC で回収されると）、解放の関数が 1 回ずつ呼ばれる */
#include "cb.h"
#include <stdio.h>
#include <string.h>

static spb_error err;
static int released;

static void show_err(spb_error *e) {
  printf("raised %.*s: %.*s\n", (int)e->cls.len, (const char *)e->cls.ptr, (int)e->msg.len, (const char *)e->msg.ptr);
  spb_cb_error_free(e);
}

static int32_t fail(spb_error *e, const char *cls, const char *msg) {
  e->cls.len = strlen(cls);
  e->cls.ptr = spb_cb_alloc(e->cls.len + 1);
  memcpy(e->cls.ptr, cls, e->cls.len + 1);
  e->msg.len = strlen(msg);
  e->msg.ptr = spb_cb_alloc(e->msg.len + 1);
  memcpy(e->msg.ptr, msg, e->msg.len + 1);
  return 1;
}

/* 解放の関数。ctx の名前を出して数える */
typedef struct { const char *name; int64_t sum; } handler;
static void on_release(void *ctx) {
  printf("released %s\n", ((handler *)ctx)->name);
  released++;
}

static int32_t on_event(void *ctx, int64_t x, spb_error *e) {
  handler *h = ctx;
  if (x == 99) return fail(e, "ArgumentError", "rejected by the host");
  h->sum += x;
  printf("%s got %lld\n", h->name, (long long)x);
  return 0;
}

/* Proc の中からコアを呼ぶ（再入） */
static int32_t on_event_reenter(void *ctx, int64_t x, spb_error *e) {
  handler *h = ctx;
  int64_t r;
  if (spb_cb_bus_apply(x, &r, e)) return 1;
  printf("%s got %lld, apply gave %lld\n", h->name, (long long)x, (long long)r);
  return 0;
}

static int32_t plus_one(void *ctx, int64_t x, int64_t *out, spb_error *e) { (void)ctx; (void)e; *out = x + 1; return 0; }

static int32_t angle(void *ctx, const uint8_t *s, size_t n, spb_bytes *out, spb_error *e) {
  (void)ctx; (void)e;
  out->len = n + 2;
  out->ptr = spb_cb_alloc(n + 2);
  out->ptr[0] = '<';
  memcpy(out->ptr + 1, s, n);
  out->ptr[n + 1] = '>';
  return 0;
}

/* オブジェクトを受け取る（呼び出しの間だけ借りたハンドル） */
static int32_t starts_with_a(void *ctx, void *item, uint8_t *out, spb_error *e) {
  (void)ctx;
  spb_bytes nm;
  if (spb_cb_item_name(item, &nm, e)) return 1;
  *out = nm.len > 0 && nm.ptr[0] == 'a';
  spb_cb_free(nm.ptr);
  return 0;
}

static int32_t on_hook(void *ctx, const uint8_t *s, size_t n, spb_error *e) {
  (void)e;
  printf("%s got %.*s\n", ((handler *)ctx)->name, (int)n, (const char *)s);
  return 0;
}

static int32_t on_click(void *ctx, const uint8_t *label, size_t n, int64_t clicks, spb_error *e) {
  (void)e;
  printf("%s: %.*s clicked %lld\n", ((handler *)ctx)->name, (int)n, (const char *)label, (long long)clicks);
  return 0;
}

int main(void) {
  handler a = { "a", 0 }, b = { "b", 0 }, r = { "reenter", 0 };
  handler fn = { "fn", 0 }, fmt = { "fmt", 0 }, filter = { "filter", 0 };
  handler click1 = { "click1", 0 }, click2 = { "click2", 0 };
  int64_t n;

  /* 保存した Proc を後の呼び出しから呼ぶ */
  if (spb_cb_bus_on(on_event, &a, on_release, &n, &err)) show_err(&err);
  if (spb_cb_bus_on(on_event, &b, on_release, &n, &err)) show_err(&err);
  printf("handlers %lld\n", (long long)n);
  if (spb_cb_bus_emit(3, &n, &err)) show_err(&err);
  if (spb_cb_bus_emit(4, &n, &err)) show_err(&err);
  printf("sums %lld %lld\n", (long long)a.sum, (long long)b.sum);

  /* Proc が返した例外 */
  if (spb_cb_bus_emit(99, &n, &err)) show_err(&err);

  /* 戻り値のある Proc と、Proc の中からの再入 */
  if (spb_cb_bus_set_fn(plus_one, &fn, on_release, &err)) show_err(&err);
  if (spb_cb_bus_apply(4, &n, &err)) show_err(&err);
  printf("apply %lld\n", (long long)n);
  if (spb_cb_bus_on(on_event_reenter, &r, on_release, &n, &err)) show_err(&err);
  if (spb_cb_bus_emit(5, &n, &err)) show_err(&err);

  /* 文字列を受け取って返す Proc */
  spb_bytes s;
  if (spb_cb_bus_set_fmt(angle, &fmt, on_release, &err)) show_err(&err);
  if (spb_cb_bus_format((const uint8_t *)"hi", 2, &s, &err)) show_err(&err);
  else { printf("format %.*s\n", (int)s.len, (const char *)s.ptr); spb_cb_free(s.ptr); }

  /* オブジェクトを受け取る Proc */
  const uint8_t *names[] = { (const uint8_t *)"apple", (const uint8_t *)"bob", (const uint8_t *)"avocado" };
  size_t lens[] = { 5, 3, 7 };
  if (spb_cb_bus_set_filter(starts_with_a, &filter, on_release, &err)) show_err(&err);
  if (spb_cb_bus_count(names, lens, 3, &n, &err)) show_err(&err);
  printf("count %lld\n", (long long)n);

  /* nil 許容の Proc: NULL を 3 つ渡すと nil */
  handler hook = { "hook", 0 };
  uint8_t fired;
  if (spb_cb_bus_set_hook(on_hook, &hook, on_release, &err)) show_err(&err);
  if (spb_cb_bus_fire_hook((const uint8_t *)"x", 1, &fired, &err)) show_err(&err);
  printf("fired %d\n", fired);
  if (spb_cb_bus_set_hook(NULL, NULL, NULL, &err)) show_err(&err);
  if (spb_cb_bus_fire_hook((const uint8_t *)"y", 1, &fired, &err)) show_err(&err);
  printf("fired %d\n", fired);

  /* Proc を返すメソッド: 番号で受け取り、_proc_call で呼び、_proc_drop で手放す */
  int64_t add5, lab, cnt, may, none, kept, greet;
  if (spb_cb_maker_adder(5, &add5, &err)) show_err(&err);
  if (spb_cb_maker_adder_proc_call(add5, 10, &n, &err)) show_err(&err);
  printf("adder %lld\n", (long long)n);
  void *apple = NULL;
  if (spb_cb_item_new((const uint8_t *)"apple", 5, &apple, &err)) show_err(&err);
  if (spb_cb_maker_labeler((const uint8_t *)"item:", 5, &lab, &err)) show_err(&err);
  if (spb_cb_maker_labeler_proc_call(lab, apple, 3, &s, &err)) show_err(&err);
  else { printf("labeler %.*s\n", (int)s.len, (const char *)s.ptr); spb_cb_free(s.ptr); }
  if (spb_cb_maker_counter(&cnt, &err)) show_err(&err);
  if (spb_cb_maker_counter_proc_call(cnt, (const uint8_t *)"abc", 3, &err)) show_err(&err);
  if (spb_cb_maker_counter_proc_call(cnt, (const uint8_t *)"de", 2, &err)) show_err(&err);
  if (spb_cb_maker_calls(&n, &err)) show_err(&err);
  printf("counter %lld\n", (long long)n);
  if (spb_cb_maker_maybe(1, &may, &err)) show_err(&err);
  if (spb_cb_maker_maybe(0, &none, &err)) show_err(&err);
  if (spb_cb_maker_maybe_proc_call(may, 4, &n, &err)) show_err(&err);
  printf("maybe %lld, none is %s\n", (long long)n, none == 0 ? "nil" : "not nil");
  /* インスタンスメソッドが返す Proc（self を閉じ込める） */
  if (spb_cb_item_greeter(apple, &greet, &err)) show_err(&err);
  spb_cb_release(apple);
  if (spb_cb_item_greeter_proc_call(greet, (const uint8_t *)"hello", 5, &s, &err)) show_err(&err);
  else { printf("greeter %.*s\n", (int)s.len, (const char *)s.ptr); spb_cb_free(s.ptr); }
  /* ホストが渡した Proc がそのまま返ってくる（呼ぶとホストの関数が動く） */
  handler keep = { "keep", 0 };
  if (spb_cb_maker_keep(plus_one, &keep, on_release, &err)) show_err(&err);
  if (spb_cb_maker_kept(&kept, &err)) show_err(&err);
  if (spb_cb_maker_kept_proc_call(kept, 41, &n, &err)) show_err(&err);
  printf("kept %lld\n", (long long)n);
  /* 手放した番号を呼ぶと例外 */
  int64_t ids[] = { add5, lab, cnt, may, greet, kept };
  if (spb_cb_maker_adder_proc_drop(add5, &err)) show_err(&err);
  if (spb_cb_maker_adder_proc_call(add5, 1, &n, &err)) show_err(&err);
  if (spb_cb_maker_labeler_proc_drop(lab, &err)) show_err(&err);
  if (spb_cb_maker_counter_proc_drop(cnt, &err)) show_err(&err);
  if (spb_cb_maker_maybe_proc_drop(may, &err)) show_err(&err);
  if (spb_cb_item_greeter_proc_drop(greet, &err)) show_err(&err);
  (void)ids;

  /* new で渡した Proc と、インスタンスメソッドでの差し替え */
  void *btn = NULL;
  if (spb_cb_button_new((const uint8_t *)"ok", 2, on_click, &click1, on_release, &btn, &err)) show_err(&err);
  if (spb_cb_button_click(btn, &n, &err)) show_err(&err);
  if (spb_cb_button_on_click(btn, on_click, &click2, on_release, &err)) show_err(&err);
  if (spb_cb_button_click(btn, &n, &err)) show_err(&err);

  /* コアが Proc を手放すと解放が届く（Button が持つ click2 は残る） */
  if (spb_cb_bus_clear(&n, &err)) show_err(&err);
  printf("cleared %lld, released %d\n", (long long)n, released);

  /* Button を手放すと、Button が持っていた Proc も解放される */
  spb_cb_release(btn);
  if (spb_cb_bus_clear(&n, &err)) show_err(&err);
  printf("released %d\n", released);

  /* 終了時にまだ保存されている Proc の解放は呼ばれない（ホストはもう終了の処理に入っている） */
  handler last = { "last", 0 };
  if (spb_cb_bus_on(on_event, &last, on_release, &n, &err)) show_err(&err);
  printf("exit with %lld handler\n", (long long)n);
  return 0;
}
