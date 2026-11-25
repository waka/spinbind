// e2e test for inheritance and polymorphism from Rust (test/e2e/inh_core)
// - Subclasses get parent methods via Deref; &Dog can be passed as &Animal
// - Values returned as the parent type are treated as subclasses via downcast / is
use inh::{zoo, Animal, Cat, Dog, Puppy};

fn main() -> inh::Result<()> {
    let dog = Dog::new("rex")?;
    let cat = zoo::cat("tama")?;
    let pup = Puppy::new("chibi")?;

    // Parent methods called on subclasses (Animal#speak dispatches to the subclass in Ruby)
    println!("dog: {} {} {}", dog.name()?, dog.speak()?, dog.fetch()?);
    println!("puppy: {} {} {}", pup.name()?, pup.speak()?, pup.fetch()?);
    println!("cat: {} {}", cat.name()?, cat.speak()?);

    // &Dog / &Puppy pass as &Animal, and &Puppy as &Dog
    println!("hear: {} / {} / {}", zoo::hear(&dog)?, zoo::hear(&cat)?, zoo::hear(&pup)?);
    println!("walk(puppy): {}", zoo::walk(&pup)?);

    // Downcast values returned as the parent type (on mismatch, Err gives back the original)
    let a0 = zoo::any(0)?;
    let a1 = zoo::any(1)?;
    println!("is: a0.is::<Dog>={} a1.is::<Dog>={} a1.is::<Cat>={}", a0.is::<Dog>(), a1.is::<Dog>(), a1.is::<Cat>());
    let d0: Dog = a0.downcast::<Dog>().expect("any(0) is a Dog");
    println!("downcast: {}", d0.fetch()?);
    match a1.downcast::<Dog>() {
        Ok(_) => println!("unexpected Dog"),
        Err(a) => println!("not a Dog: {}", a.name()?),
    }

    // Upcasts (by value) and identity
    let as_animal: Animal = pup.clone().into();
    println!("upcast same object: {}", as_animal.same_object(&pup));
    let back: Puppy = as_animal.downcast::<Puppy>().expect("still a Puppy");
    println!("round trip: {}", back.speak()?);

    // Hash with parent-type values (Dog / Cat can be mixed), and downcasting the received values
    println!("voices: {}", zoo::voices([("a", &*dog), ("b", &*cat)])?);
    // Parent-type arrays: received as Vec<Animal>, passed as &[Animal] / &[&Animal]
    let all = zoo::all()?;
    let kinds: Vec<String> = all.iter().map(|a| format!("{}:{}", a.name().unwrap(), a.is::<Dog>())).collect();
    println!("all: {:?}", kinds);
    println!("chorus: {}", zoo::chorus(&all)?);
    println!("chorus(mixed): {}", zoo::chorus(&[&*dog, &*cat, &**pup])?);
    let dogs = zoo::dogs()?;
    println!("dogs: {} / walk_all: {}", dogs.len(), zoo::walk_all(&dogs)?);
    match zoo::walk_all(&[&dog, &Dog::new("x")?]) {
        Ok(s) => println!("walk_all(dogs): {}", s),
        Err(e) => println!("unexpected: {}", e),
    }
    println!("cats: {}", zoo::cats()?.iter().map(|c| c.name().unwrap()).collect::<Vec<_>>().join(","));
    // Class methods (associated functions); inherited ones exist on subclasses too
    let created = Dog::create("made")?;
    println!("Dog::create is Dog: {}, Puppy::create is Puppy: {}", created.is::<Dog>(), Puppy::create("pp")?.is::<Puppy>());
    println!("Cat::add: {} / Dog::kind: {} / Puppy::kind: {}", Cat::add(2, 3)?, Dog::kind()?, Puppy::kind()?);
    // Integer-keyed Hash whose values mix subclasses
    let num = zoo::numbered()?;
    println!("numbered: 1 is Dog {}, 2 is Cat {} / num_voices: {}", num[&1].is::<Dog>(), num[&2].is::<Cat>(), zoo::num_voices(&num)?);
    println!("num_voices(mixed): {}", zoo::num_voices([(7, &**pup), (8, &*cat)])?);
    // Nullable parent-type array
    println!("opt_chorus: {} / {}", zoo::opt_chorus(None)?, zoo::opt_chorus(Some(&[&*dog, &**pup]))?);
    let ma = zoo::maybe_all(0)?.unwrap();
    println!("maybe_all: {} {} / first is Dog: {}", zoo::maybe_all(-1)?.is_none(), ma.len(), ma[0].is::<Dog>());
    let pets = zoo::pets()?;
    let mut keys: Vec<&String> = pets.keys().collect();
    keys.sort();
    for k in keys {
        let p = &pets[k];
        println!("pet {}: {} dog={}", k, p.speak()?, p.is::<Dog>());
    }
    Ok(())
}
