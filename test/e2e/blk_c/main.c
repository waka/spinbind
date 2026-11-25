/* e2e test for blocks (used up within the call) from C (test/e2e/blk_core).
   A block is a host function pointer plus a state pointer (void *).
   - Passing values (ints, floats, bools, strings, objects) and block return values
   - Reentrancy: calling the core from a block (and nested blocks)
   - An exception returned by a block becomes the Ruby exception of the whole call */
#include "blk.h"
#include <stdio.h>
#include <string.h>

static spb_error err;

static void show_err(spb_error *e) {
  printf("raised %.*s: %.*s\n", (int)e->cls.len, (const char *)e->cls.ptr, (int)e->msg.len, (const char *)e->msg.ptr);
  spb_blk_error_free(e);
}

/* Raises from the block on the host side (cls / msg are allocated with spb_blk_alloc) */
static int32_t fail(spb_error *e, const char *cls, const char *msg) {
  e->cls.len = strlen(cls);
  e->cls.ptr = spb_blk_alloc(e->cls.len + 1);
  memcpy(e->cls.ptr, cls, e->cls.len + 1);
  e->msg.len = strlen(msg);
  e->msg.ptr = spb_blk_alloc(e->msg.len + 1);
  memcpy(e->msg.ptr, msg, e->msg.len + 1);
  return 1;
}

typedef struct { int64_t sum; int64_t calls; int64_t stop_at; } acc;

static int32_t on_each(void *ctx, int64_t i, spb_error *e) {
  acc *a = ctx;
  if (i == a->stop_at) return fail(e, "ArgumentError", "stopped by the host");
  a->sum += i;
  a->calls++;
  return 0;
}
static int32_t on_square(void *ctx, int64_t i, int64_t *out, spb_error *e) { (void)ctx; (void)e; *out = i * i; return 0; }
static int32_t on_long(void *ctx, const uint8_t *s, size_t n, uint8_t *out, spb_error *e) { (void)ctx; (void)s; (void)e; *out = n > 1; return 0; }
static int32_t on_render(void *ctx, int64_t i, double f, spb_bytes *out, spb_error *e) {
  (void)ctx; (void)e;
  char buf[64];
  int n = snprintf(buf, sizeof buf, "%lld:%.1f", (long long)i, f);
  out->ptr = spb_blk_alloc((size_t)n);
  memcpy(out->ptr, buf, (size_t)n);
  out->len = (size_t)n;
  return 0;
}
static int32_t on_scale(void *ctx, double x, double *out, spb_error *e) { (void)ctx; (void)e; *out = x + 1.0; return 0; }
static int32_t on_name(void *ctx, int64_t i, spb_bytes *out, spb_error *e) { return on_render(ctx, i, 0.0, out, e); }

/* Block taking an object; calls back into the core and nests another block */
typedef struct { char names[128]; int64_t hits; int64_t inner; } bag_acc;
static int32_t on_inner(void *ctx, int64_t i, spb_error *e) { (void)e; ((bag_acc *)ctx)->inner += i; return 0; }
static int32_t on_item(void *ctx, void *item, spb_error *e) {
  bag_acc *a = ctx;
  spb_bytes nm;
  int64_t h, r;
  if (spb_blk_item_name(item, &nm, e)) return 1;
  strncat(a->names, (const char *)nm.ptr, sizeof a->names - strlen(a->names) - 2);
  strcat(a->names, ",");
  spb_blk_free(nm.ptr);
  if (spb_blk_item_hit(item, &h, e)) return 1;
  a->hits += h;
  if (spb_blk_blk_each_n(3, on_inner, a, &r, e)) return 1;
  return 0;
}
static int32_t on_count(void *ctx, const uint8_t *name, size_t n, int64_t k, uint8_t *out, spb_error *e) {
  (void)ctx; (void)name; (void)e;
  *out = (int64_t)n + k > 4;
  return 0;
}

int main(void) {
  int64_t r;
  acc a = { 0, 0, -1 };
  if (spb_blk_blk_each_n(4, on_each, &a, &r, &err)) show_err(&err);
  printf("each_n: ret=%lld sum=%lld calls=%lld\n", (long long)r, (long long)a.sum, (long long)a.calls);
  if (spb_blk_blk_map_sum(4, on_square, NULL, &r, &err)) show_err(&err);
  printf("map_sum: %lld\n", (long long)r);

  const uint8_t *xs[3] = { (const uint8_t *)"a", (const uint8_t *)"bb", (const uint8_t *)"ccc" };
  size_t xl[3] = { 1, 2, 3 };
  spb_list pl;
  if (spb_blk_blk_pick(xs, xl, 3, on_long, NULL, &pl, &err)) show_err(&err);
  printf("pick: %zu items, first %s\n", pl.len, (const char *)((spb_bytes *)pl.ptr)[0].ptr);
  spb_blk_free(pl.ptr);

  spb_bytes s;
  if (spb_blk_blk_render(3, on_render, NULL, &s, &err)) show_err(&err);
  printf("render: %.*s\n", (int)s.len, (const char *)s.ptr);
  spb_blk_free(s.ptr);
  double d;
  if (spb_blk_blk_scale(1.5, on_scale, NULL, &d, &err)) show_err(&err);
  printf("scale: %.1f\n", d);

  /* Exception returned by a block */
  acc b = { 0, 0, 2 };
  if (spb_blk_blk_each_n(5, on_each, &b, &r, &err)) show_err(&err);
  printf("after error: calls=%lld\n", (long long)b.calls);

  /* Objects, reentrancy, nesting */
  void *bag;
  if (spb_blk_bag_s_build(3, on_name, NULL, &bag, &err)) show_err(&err);
  bag_acc ba = { "", 0, 0 };
  if (spb_blk_bag_each_item(bag, on_item, &ba, &r, &err)) show_err(&err);
  printf("each_item: ret=%lld names=%s hits=%lld inner=%lld\n", (long long)r, ba.names, (long long)ba.hits, (long long)ba.inner);
  if (spb_blk_bag_count_if(bag, 2, on_count, NULL, &r, &err)) show_err(&err);
  printf("count_if: %lld\n", (long long)r);
  spb_blk_release(bag);

  if (spb_blk_blk_plain(41, &r, &err)) show_err(&err);
  printf("plain: %lld\n", (long long)r);
  return 0;
}
