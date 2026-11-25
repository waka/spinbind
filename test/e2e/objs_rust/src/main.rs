// e2e test for passing objects from Rust
use objs::{shop, Basket, Item, TodoList};

fn main() -> objs::Result<()> {
    let apple = Item::new("apple", 120)?;
    let pear = Item::new("pear", 90)?;
    println!("name/price: {} {}", apple.name()?, apple.price()?);
    println!("total: {} {}", shop::total(&apple, Some(&pear))?, shop::total(&apple, None)?);

    // same_object is true when the same Ruby object comes back
    let cheap = shop::cheapest(&apple, &pear)?;
    println!("cheapest is pear: {}", cheap.same_object(&pear));

    // State changes are visible through other references to the same object
    let alias = apple.clone();
    apple.discount(50)?;
    println!("label via alias: {}", shop::label(Some(&alias))?);
    println!("label(nil): {}", shop::label(None)?);

    let list = TodoList::new(3)?;
    println!("empty? {}", list.is_empty()?);
    list.add("milk")?;
    list.add("bread")?;
    let other = TodoList::new(5)?;
    other.add("butter")?;
    let merged = list.merge(&other)?;
    println!("merged: {:?} cap={}", merged.items()?, merged.cap()?);
    println!("find: {:?} {:?}", merged.find("br")?, merged.find("zz")?);

    list.add("eggs")?;
    match list.add("jam") {
        Ok(_) => println!("unexpected ok"),
        Err(e) => println!("full: {}: {}", e.class, e.message),
    }

    // Create and drop many (Drop releases, GC collects); held references survive
    for i in 0..100_000 {
        let tmp = Item::new(&format!("tmp-{}", i), i)?;
        drop(tmp);
    }
    println!("pear still alive: {}", pear.name()?);

    // Usable from another thread (Send + Sync)
    let shared = std::sync::Arc::new(TodoList::new(10_000)?);
    let hs: Vec<_> = (0..4)
        .map(|t| {
            let l = shared.clone();
            std::thread::spawn(move || {
                for i in 0..1000 {
                    l.add(&format!("t{}-{}", t, i)).unwrap();
                }
            })
        })
        .collect();
    for h in hs {
        h.join().unwrap();
    }
    println!("threads: {}", shared.items()?.len());

    // Object arrays: received as Vec<Item>, passed as &[Item] or &[&Item]
    let bundle = shop::bundle(3)?;
    println!("bundle: {} items, sum {}", bundle.len(), shop::sum(&bundle)?);
    let cheap = shop::cheaper(&[&bundle[0], &bundle[2], &apple], 25)?;
    println!("cheaper: {} items, first is bundle[0]: {}", cheap.len(), cheap[0].same_object(&bundle[0]));

    // Arrays via instance methods and constructor; temporary Items survive Drop because Basket holds them
    let basket = Basket::new(&[Item::new("x", 5)?, Item::new("y", 50)?])?;
    for i in 0..100_000 {
        drop(Item::new(&format!("t-{}", i), i)?);
    }
    let n = basket.add_all(&[Item::new("z", 7)?])?;
    let names: Vec<String> = basket.cheaper_than(10)?.iter().map(|x| x.name()).collect::<objs::Result<_>>()?;
    println!("basket: {} items, cheaper_than(10): {:?}, items: {}", n, names, basket.items()?.len());

    // Hash with object values: received as HashMap<String, Item>, passed as e.g. (&str, &Item) pairs
    let cat = shop::catalog(2)?;
    let mut keys: Vec<&String> = cat.keys().collect();
    keys.sort();
    println!("catalog: {} entries {:?}, hprice {}", cat.len(), keys, shop::hprice(&cat)?);
    let picked = shop::pick(&cat, "k1")?.unwrap();
    println!("pick(k1) is the same object: {}", picked.same_object(&cat["k1"]));
    println!("pick(zz): {:?}", shop::pick(vec![("a", &apple)], "zz")?.is_none());
    println!("hcount: {} {}", shop::hcount(None)?, shop::hcount(Some(&[("a", &apple), ("b", &pear)]))?);
    println!("caps: {}", shop::caps([("l", &list), ("o", &other)])?);
    // Integer-keyed Hash with object values
    let ids = shop::id_map(2)?;
    let mut ks: Vec<&i64> = ids.keys().collect();
    ks.sort();
    println!("id_map: {:?}, id_total {}", ks, shop::id_total(&ids)?);
    println!("id_pick(20) is the same object: {}", shop::id_pick(&ids, 20)?.unwrap().same_object(&ids[&20]));
    println!("id_count: {} {}", shop::id_count(None)?, shop::id_count(Some(&[(1, &apple), (2, &pear)]))?);
    // Nullable object array
    println!("opt_sum: {} {}", shop::opt_sum(Some(&[&apple, &pear]))?, shop::opt_sum(None)?);
    println!("maybe_bundle: {:?} {:?}", shop::maybe_bundle(-1)?.map(|v| v.len()), shop::maybe_bundle(2)?.map(|v| v.len()));
    match shop::big_key() {
        Ok(_) => println!("big_key: unexpected ok"),
        Err(e) => println!("big_key: {}", e.class),
    }
    let free = Item::free("gift")?;
    println!("Item::free: {} {}", free.name()?, free.price()?);
    Ok(())
}
