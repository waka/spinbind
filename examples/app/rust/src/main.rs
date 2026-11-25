// Example app for the spinbind-generated Rust bindings
use hoge_core::{hoge, TodoList};
use std::collections::HashMap;

fn main() -> Result<(), hoge_core::Error> {
    println!("add: {}", hoge::add(40, 2)?);
    println!("greet: {}", hoge::greet("Rust")?);
    println!("find_index(9): {:?}", hoge::find_index(&[5, 7, 9], 9)?);
    println!("find_index(4): {:?}", hoge::find_index(&[5, 7, 9], 4)?);
    println!("half(7): {:?}", hoge::half(Some(7))?);
    println!("half(nil): {:?}", hoge::half(None)?);
    println!("positive?(-3): {}", hoge::is_positive(-3)?);

    // Both &[&str] and Vec<String> are accepted
    println!("lengths: {:?}", hoge::lengths(&["a", "bcd", ""])?);
    let owned = vec!["日本語".to_string(), "xy".to_string()];
    println!("lengths(owned): {:?}", hoge::lengths(&owned)?);

    println!("sum: {}", hoge::sum(&[0.5, 1.25, 2.0])?);
    println!("sum(empty): {}", hoge::sum(&[])?);

    let counts: HashMap<String, i64> = hoge::word_count("b a b c b")?;
    let mut sorted: Vec<_> = counts.into_iter().collect();
    sorted.sort();
    println!("word_count: {:?}", sorted);

    match hoge::check(0) {
        Ok(v) => println!("check(0): {}", v),
        Err(e) => println!("check(0) raised {}: {}", e.class, e.message),
    }
    println!("check(5): {}", hoge::check(5)?);

    // Todo list: classes and objects, blocks, stored Procs, exceptions
    let list = TodoList::new("home")?;
    // Stored Proc (an Fn + Send + Sync + 'static closure), called on every add and complete
    list.on_change(|event, item| {
        println!("change: {} {}", event, item.title()?);
        Ok(())
    })?;
    let milk = list.add("milk")?;
    list.add("bread")?;
    list.add("eggs")?;
    list.complete(milk.id()?)?;
    // Block (FnMut closure; may mutate outer variables)
    let mut seen = 0;
    let n = list.each_pending(|item| {
        println!("pending: #{} {}", item.id()?, item.title()?);
        seen += 1;
        Ok(())
    })?;
    println!("pending count: {}", n);
    // Same Ruby object, so milk sees the result of complete
    println!("milk done?: {}", milk.is_done()?);
    match list.complete(99) {
        Ok(_) => println!("complete(99): unexpected ok"),
        Err(e) => println!("complete(99) raised {}: {}", e.class, e.message),
    }
    let titles = list.tasks()?.iter().map(|t| t.title()).collect::<Result<Vec<_>, _>>()?;
    println!("tasks: {}", titles.join(", "));
    assert_eq!(seen, n);

    // Calls from several threads (serialized inside the library)
    let handles: Vec<_> = (0..4)
        .map(|t| {
            std::thread::spawn(move || {
                for i in 0..2000 {
                    let name = format!("w{}-{}", t, i);
                    assert_eq!(hoge::greet(&name).unwrap(), format!("Hello, {}!", name));
                }
            })
        })
        .collect();
    for h in handles {
        h.join().expect("worker panicked");
    }
    println!("threads: ok");
    Ok(())
}
