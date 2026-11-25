/* Checks object handles from C (lifetime, GC, detecting released handles) */
#include <stdio.h>
#include <string.h>
#include "objs.h"

static void show_err(spb_error *e) {
  printf("raised %s: %s\n", (char *)e->cls.ptr, (char *)e->msg.ptr);
  spb_objs_error_free(e);
}

int main(void) {
  spb_error err;
  void *apple = NULL, *pear = NULL, *list = NULL, *cheap = NULL;
  int64_t n;
  spb_bytes s;

  spb_objs_item_new((const uint8_t *)"apple", 5, 120, &apple, &err);
  spb_objs_item_new((const uint8_t *)"pear", 4, 90, &pear, &err);
  spb_objs_shop_total(apple, pear, &n, &err);
  printf("total: %lld\n", (long long)n);
  spb_objs_shop_total(apple, NULL, &n, &err);
  printf("total(nil): %lld\n", (long long)n);

  /* The same object comes back as the same handle */
  spb_objs_shop_cheapest(apple, pear, &cheap, &err);
  printf("cheapest is pear: %d\n", cheap == pear);
  spb_objs_release(cheap);

  /* Holds state (instance variable writes are visible) */
  spb_objs_item_discount(apple, 50, &err);
  spb_objs_shop_label(apple, &s, &err);
  printf("label: %s\n", (char *)s.ptr);
  spb_objs_free(s.ptr);

  /* Objects held by handles survive heavy allocation and GC */
  spb_objs_todo_list_new(1000000, &list, &err);
  for (int i = 0; i < 200000; i++) {
    char buf[32];
    int len = snprintf(buf, sizeof buf, "task-%d", i);
    void *tmp = NULL;
    spb_objs_item_new((const uint8_t *)buf, (size_t)len, i, &tmp, &err);
    spb_objs_release(tmp);                       /* release at once; GC collects it */
    if (i % 1000 == 0) spb_objs_todo_list_add(list, (const uint8_t *)buf, (size_t)len, &n, &err);
  }
  printf("list size: %lld\n", (long long)n);
  spb_objs_item_name(pear, &s, &err);
  printf("pear still alive: %s\n", (char *)s.ptr);
  spb_objs_free(s.ptr);

  /* Exceptions */
  void *small = NULL;
  spb_objs_todo_list_new(1, &small, &err);
  spb_objs_todo_list_add(small, (const uint8_t *)"a", 1, &n, &err);
  if (spb_objs_todo_list_add(small, (const uint8_t *)"b", 1, &n, &err)) show_err(&err);

  /* Released handles are detected */
  spb_objs_release(small);
  if (spb_objs_todo_list_add(small, (const uint8_t *)"c", 1, &n, &err)) show_err(&err);
  /* NULL cannot be passed for a non-nullable parameter */
  if (spb_objs_shop_total(NULL, NULL, &n, &err)) show_err(&err);
  /* A handle of another class is a TypeError (never read as the wrong struct) */
  if (spb_objs_shop_total(list, NULL, &n, &err)) show_err(&err);

  /* Object arrays: release each received handle, free the array with spb_objs_free */
  spb_list bl;
  if (spb_objs_shop_bundle(3, &bl, &err)) show_err(&err);
  void **bs = (void **)bl.ptr;
  int64_t sum;
  if (spb_objs_shop_sum((void *const *)bs, bl.len, &sum, &err)) show_err(&err);
  printf("bundle: %zu items, sum %lld\n", bl.len, (long long)sum);
  spb_list cl;
  if (spb_objs_shop_cheaper((void *const *)bs, bl.len, 25, &cl, &err)) show_err(&err);
  printf("cheaper: %zu items, first is bundle[0]: %d\n", cl.len, cl.len > 0 && ((void **)cl.ptr)[0] == bs[0]);
  for (size_t k = 0; k < cl.len; k++) spb_objs_release(((void **)cl.ptr)[k]);
  spb_objs_free(cl.ptr);
  /* A released handle inside an array is detected */
  void *mixed[2] = { bs[0], small };
  if (spb_objs_shop_sum(mixed, 2, &sum, &err)) show_err(&err);
  for (size_t k = 0; k < bl.len; k++) spb_objs_release(bs[k]);
  spb_objs_free(bl.ptr);

  /* Arrays via instance methods and constructor; elements held by Basket survive the host's release */
  void *x, *y, *basket;
  spb_objs_item_new((const uint8_t *)"x", 1, 5, &x, &err);
  spb_objs_item_new((const uint8_t *)"y", 1, 50, &y, &err);
  void *xy[2] = { x, y };
  if (spb_objs_basket_new(xy, 2, &basket, &err)) show_err(&err);
  spb_objs_release(x);
  spb_objs_release(y);
  for (int k = 0; k < 100000; k++) {
    void *t;
    spb_objs_item_new((const uint8_t *)"t", 1, k, &t, &err);
    spb_objs_release(t);
  }
  void *z;
  spb_objs_item_new((const uint8_t *)"z", 1, 7, &z, &err);
  if (spb_objs_basket_add_all(basket, &z, 1, &sum, &err)) show_err(&err);
  spb_objs_release(z);
  spb_list il;
  if (spb_objs_basket_cheaper_than(basket, 10, &il, &err)) show_err(&err);
  printf("basket: %lld items, cheaper_than(10):", (long long)sum);
  for (size_t k = 0; k < il.len; k++) {
    spb_bytes nm;
    void *h = ((void **)il.ptr)[k];
    if (spb_objs_item_name(h, &nm, &err) == 0) { printf(" %s", (const char *)nm.ptr); spb_objs_free(nm.ptr); }
    spb_objs_release(h);
  }
  printf("\n");
  spb_objs_free(il.ptr);
  spb_objs_release(basket);

  /* Hash with object values: keys come as a String array, values as a handle array */
  spb_list hk, hv;
  if (spb_objs_shop_catalog(2, &hk, &hv, &err)) show_err(&err);
  spb_bytes *ks = (spb_bytes *)hk.ptr;
  void **vs = (void **)hv.ptr;
  const uint8_t *kp[2];
  size_t kl[2];
  for (size_t k = 0; k < hk.len; k++) { kp[k] = ks[k].ptr; kl[k] = ks[k].len; }
  if (spb_objs_shop_hprice(kp, kl, (void *const *)vs, hv.len, &sum, &err)) show_err(&err);
  printf("catalog: %zu entries (%s, %s), hprice %lld\n", hk.len, (const char *)ks[0].ptr, (const char *)ks[1].ptr, (long long)sum);
  void *picked;
  if (spb_objs_shop_pick(kp, kl, (void *const *)vs, hv.len, (const uint8_t *)"k1", 2, &picked, &err)) show_err(&err);
  printf("pick(k1) is the same object: %d\n", picked == vs[1]);
  spb_objs_release(picked);
  if (spb_objs_shop_hcount(NULL, NULL, NULL, 0, 1, &sum, &err)) show_err(&err);
  printf("hcount(nil): %lld\n", (long long)sum);
  for (size_t k = 0; k < hv.len; k++) spb_objs_release(vs[k]);
  spb_objs_free(hk.ptr);
  spb_objs_free(hv.ptr);

  /* Integer-keyed Hash with object values: keys as an int64_t array, values as a handle array */
  spb_list ik, iv;
  if (spb_objs_shop_id_map(2, &ik, &iv, &err)) show_err(&err);
  int64_t *ids = (int64_t *)ik.ptr;
  if (spb_objs_shop_id_total(ids, (void *const *)iv.ptr, iv.len, &sum, &err)) show_err(&err);
  printf("id_map: keys %lld %lld, id_total %lld\n", (long long)ids[0], (long long)ids[1], (long long)sum);
  void *ip;
  if (spb_objs_shop_id_pick(ids, (void *const *)iv.ptr, iv.len, 20, &ip, &err)) show_err(&err);
  printf("id_pick(20) is the same object: %d\n", ip == ((void **)iv.ptr)[1]);
  spb_objs_release(ip);
  for (size_t k = 0; k < iv.len; k++) spb_objs_release(((void **)iv.ptr)[k]);
  spb_objs_free(ik.ptr);
  spb_objs_free(iv.ptr);
  /* Nullable object array */
  void *two[2] = { apple, pear };
  if (spb_objs_shop_opt_sum(two, 2, 0, &sum, &err)) show_err(&err);
  printf("opt_sum: %lld", (long long)sum);
  if (spb_objs_shop_opt_sum(NULL, 0, 1, &sum, &err)) show_err(&err);
  printf(" %lld\n", (long long)sum);
  spb_list ml;
  uint8_t mnil;
  if (spb_objs_shop_maybe_bundle(-1, &ml, &mnil, &err)) show_err(&err);
  printf("maybe_bundle(-1): nil=%d\n", mnil);
  if (spb_objs_shop_maybe_bundle(2, &ml, &mnil, &err)) show_err(&err);
  printf("maybe_bundle(2): nil=%d len=%zu\n", mnil, ml.len);
  for (size_t k = 0; k < ml.len; k++) spb_objs_release(((void **)ml.ptr)[k]);
  spb_objs_free(ml.ptr);
  /* A key that does not fit in int64 is a TypeError */
  if (spb_objs_shop_big_key(&ik, &iv, &err)) show_err(&err);

  spb_objs_release(apple);
  spb_objs_release(pear);
  spb_objs_release(list);
  return 0;
}
