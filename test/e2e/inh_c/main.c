/* e2e test for inheritance and polymorphism from C (test/e2e/inh_core).
   - Subclass handles can be passed as the parent type (Ruby calls the subclass implementation)
   - Handles of sibling or unrelated classes are a TypeError
   - Values of a Hash typed with the parent class each keep their own class */
#include "inh.h"
#include <stdio.h>
#include <string.h>

static void show_err(spb_error *e) {
  printf("raised %.*s: %.*s\n", (int)e->cls.len, (const char *)e->cls.ptr, (int)e->msg.len, (const char *)e->msg.ptr);
  spb_inh_error_free(e);
}

static void print_str(const char *label, int32_t rc, spb_bytes *s, spb_error *e) {
  if (rc) { show_err(e); return; }
  printf("%s: %.*s\n", label, (int)s->len, (const char *)s->ptr);
  spb_inh_free(s->ptr);
}

int main(void) {
  spb_error err;
  spb_bytes s;
  void *dog, *cat, *any;
  spb_inh_zoo_dog((const uint8_t *)"rex", 3, &dog, &err);
  spb_inh_zoo_cat((const uint8_t *)"tama", 4, &cat, &err);

  /* Pass a subclass where the parent type (Animal) is expected */
  print_str("hear(dog)", spb_inh_zoo_hear(dog, &s, &err), &s, &err);
  print_str("hear(cat)", spb_inh_zoo_hear(cat, &s, &err), &s, &err);
  /* Call a parent method through a subclass handle (Animal#speak dispatches to Dog#speak in Ruby) */
  print_str("animal_speak(dog)", spb_inh_animal_speak(dog, &s, &err), &s, &err);
  print_str("animal_name(cat)", spb_inh_animal_name(cat, &s, &err), &s, &err);

  /* Subclass-typed (Dog) parameter: Dog passes, sibling Cat is a TypeError */
  print_str("walk(dog)", spb_inh_zoo_walk(dog, &s, &err), &s, &err);
  print_str("walk(cat)", spb_inh_zoo_walk(cat, &s, &err), &s, &err);
  print_str("dog_fetch(cat)", spb_inh_dog_fetch(cat, &s, &err), &s, &err);

  /* Return value of the parent type (actually a Dog and a Cat) */
  for (int i = 0; i < 2; i++) {
    if (spb_inh_zoo_any(i, &any, &err)) { show_err(&err); continue; }
    print_str(i == 0 ? "hear(any(0))" : "hear(any(1))", spb_inh_zoo_hear(any, &s, &err), &s, &err);
    spb_inh_release(any);
  }

  /* Hash with parent-type values: with Dog and Cat inside, each one's speak is called */
  const uint8_t *kp[2] = { (const uint8_t *)"a", (const uint8_t *)"b" };
  size_t kl[2] = { 1, 1 };
  void *vals[2] = { dog, cat };
  print_str("voices", spb_inh_zoo_voices(kp, kl, vals, 2, &s, &err), &s, &err);
  /* Receive a Hash with subclass values */
  spb_list hk, hv;
  if (spb_inh_zoo_pets(&hk, &hv, &err) == 0) {
    printf("pets: %zu\n", hk.len);
    for (size_t k = 0; k < hv.len; k++) {
      void *p = ((void **)hv.ptr)[k];
      print_str((const char *)((spb_bytes *)hk.ptr)[k].ptr, spb_inh_zoo_hear(p, &s, &err), &s, &err);
      spb_inh_release(p);
    }
    spb_inh_free(hk.ptr);
    spb_inh_free(hv.ptr);
  } else {
    show_err(&err);
  }

  /* Inherited methods and initialize: Dog.new / Puppy.new take Animal's initialize arguments */
  void *d2, *pup;
  if (spb_inh_dog_new((const uint8_t *)"pochi", 5, &d2, &err)) show_err(&err);
  if (spb_inh_puppy_new((const uint8_t *)"chibi", 5, &pup, &err)) show_err(&err);
  print_str("dog_name(new dog)", spb_inh_dog_name(d2, &s, &err), &s, &err);
  print_str("puppy_name", spb_inh_puppy_name(pup, &s, &err), &s, &err);
  print_str("puppy_fetch", spb_inh_puppy_fetch(pup, &s, &err), &s, &err);
  print_str("puppy_speak", spb_inh_puppy_speak(pup, &s, &err), &s, &err);
  /* A grandchild passes as both its parent (Dog) and grandparent (Animal) type */
  print_str("walk(puppy)", spb_inh_zoo_walk(pup, &s, &err), &s, &err);
  print_str("hear(puppy)", spb_inh_zoo_hear(pup, &s, &err), &s, &err);
  /* A parent instance cannot be passed to a subclass method */
  void *an;
  if (spb_inh_animal_new((const uint8_t *)"x", 1, &an, &err)) show_err(&err);
  print_str("dog_name(animal)", spb_inh_dog_name(an, &s, &err), &s, &err);
  /* Actual class (id of the nearest exported class) and is_a */
  void *a0;
  spb_inh_zoo_any(1, &a0, &err);
  printf("class_of: dog=%d cat=%d puppy=%d animal=%d any(1)=%d\n", spb_inh_class_of(dog) == spb_inh_class_Dog,
         spb_inh_class_of(cat) == spb_inh_class_Cat, spb_inh_class_of(pup) == spb_inh_class_Puppy,
         spb_inh_class_of(an) == spb_inh_class_Animal, spb_inh_class_of(a0) == spb_inh_class_Cat);
  printf("is_a: puppy<Animal=%d puppy<Dog=%d cat<Dog=%d animal<Dog=%d\n", spb_inh_is_a(pup, spb_inh_class_Animal),
         spb_inh_is_a(pup, spb_inh_class_Dog), spb_inh_is_a(cat, spb_inh_class_Dog), spb_inh_is_a(an, spb_inh_class_Dog));
  spb_inh_release(a0);
  spb_inh_release(an);
  /* Released handles give -1 / 0 */
  printf("released: class_of=%d is_a=%d\n", spb_inh_class_of(an), spb_inh_is_a(an, spb_inh_class_Animal));
  /* Parent-type arrays: returning a mixed array (boxed) and receiving one (pointer array) */
  spb_list al;
  if (spb_inh_zoo_all(&al, &err) == 0) {
    void **as = (void **)al.ptr;
    printf("all: %zu, class_of:", al.len);
    for (size_t k = 0; k < al.len; k++) printf(" %d", spb_inh_class_of(as[k]));
    printf("\n");
    print_str("chorus(all)", spb_inh_zoo_chorus((void *const *)as, al.len, &s, &err), &s, &err);
    /* A Cat in an Array[Dog] argument is a TypeError */
    print_str("walk_all(all)", spb_inh_zoo_walk_all((void *const *)as, al.len, &s, &err), &s, &err);
    for (size_t k = 0; k < al.len; k++) spb_inh_release(as[k]);
    spb_inh_free(al.ptr);
  } else {
    show_err(&err);
  }
  void *dp[2] = { d2, pup };
  print_str("walk_all(dog, puppy)", spb_inh_zoo_walk_all(dp, 2, &s, &err), &s, &err);
  spb_inh_release(d2);
  spb_inh_release(pup);

  /* Class method: called on a subclass, the inherited create's new builds a subclass instance */
  void *c1, *c2, *c3;
  int64_t n;
  spb_inh_animal_s_create((const uint8_t *)"a", 1, &c1, &err);
  spb_inh_dog_s_create((const uint8_t *)"d", 1, &c2, &err);
  spb_inh_puppy_s_create((const uint8_t *)"p", 1, &c3, &err);
  printf("create: animal=%d dog=%d puppy=%d\n", spb_inh_class_of(c1) == spb_inh_class_Animal,
         spb_inh_class_of(c2) == spb_inh_class_Dog, spb_inh_class_of(c3) == spb_inh_class_Puppy);
  spb_inh_cat_s_add(2, 3, &n, &err);
  printf("cat.add: %lld\n", (long long)n);
  print_str("puppy.kind", spb_inh_puppy_s_kind(&s, &err), &s, &err);
  spb_inh_release(c1);
  spb_inh_release(c2);
  spb_inh_release(c3);

  spb_inh_release(dog);
  spb_inh_release(cat);
  return 0;
}
