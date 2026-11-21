// 継承とポリモーフィズムを Rust から通す e2e テスト（test/e2e/inh_core）
// - 子クラスは Deref で親のメソッドが使え、&Dog は &Animal の引数に渡せる
// - 親の型で返ったものは downcast / is で子として扱う
use inh::{zoo, Animal, Cat, Dog, Puppy};

fn main() -> inh::Result<()> {
    let dog = Dog::new("rex")?;
    let cat = zoo::cat("tama")?;
    let pup = Puppy::new("chibi")?;

    // 親のメソッドを子で呼ぶ（Animal#speak は Ruby 側で子の実装に振り分けられる）
    println!("dog: {} {} {}", dog.name()?, dog.speak()?, dog.fetch()?);
    println!("puppy: {} {} {}", pup.name()?, pup.speak()?, pup.fetch()?);
    println!("cat: {} {}", cat.name()?, cat.speak()?);

    // &Dog / &Puppy は &Animal の引数に、&Puppy は &Dog の引数に渡せる
    println!("hear: {} / {} / {}", zoo::hear(&dog)?, zoo::hear(&cat)?, zoo::hear(&pup)?);
    println!("walk(puppy): {}", zoo::walk(&pup)?);

    // 親の型で返ったものを downcast する（違えば Err で元の値が戻る）
    let a0 = zoo::any(0)?;
    let a1 = zoo::any(1)?;
    println!("is: a0.is::<Dog>={} a1.is::<Dog>={} a1.is::<Cat>={}", a0.is::<Dog>(), a1.is::<Dog>(), a1.is::<Cat>());
    let d0: Dog = a0.downcast::<Dog>().expect("any(0) is a Dog");
    println!("downcast: {}", d0.fetch()?);
    match a1.downcast::<Dog>() {
        Ok(_) => println!("unexpected Dog"),
        Err(a) => println!("not a Dog: {}", a.name()?),
    }

    // アップキャスト（値）と、同一性
    let as_animal: Animal = pup.clone().into();
    println!("upcast same object: {}", as_animal.same_object(&pup));
    let back: Puppy = as_animal.downcast::<Puppy>().expect("still a Puppy");
    println!("round trip: {}", back.speak()?);

    // 親の型を値にする Hash（Dog / Cat を混ぜて渡せる）と、受け取った値の downcast
    println!("voices: {}", zoo::voices([("a", &*dog), ("b", &*cat)])?);
    // 親の型の配列: Vec<Animal> で受け取り、&[Animal] / &[&Animal] で渡す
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
    // クラスメソッド（関連関数）。継承したものも子クラスに生える
    let created = Dog::create("made")?;
    println!("Dog::create is Dog: {}, Puppy::create is Puppy: {}", created.is::<Dog>(), Puppy::create("pp")?.is::<Puppy>());
    println!("Cat::add: {} / Dog::kind: {} / Puppy::kind: {}", Cat::add(2, 3)?, Dog::kind()?, Puppy::kind()?);
    // Integer キーで、値に子クラスが混ざる Hash
    let num = zoo::numbered()?;
    println!("numbered: 1 is Dog {}, 2 is Cat {} / num_voices: {}", num[&1].is::<Dog>(), num[&2].is::<Cat>(), zoo::num_voices(&num)?);
    println!("num_voices(mixed): {}", zoo::num_voices([(7, &**pup), (8, &*cat)])?);
    // nil 許容の親の型の配列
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
