// spinbind が生成した Rust バインディングの動作確認用アプリ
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

    // &[&str] も Vec<String> も渡せる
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

    // タスク管理: クラスとオブジェクト、ブロック、保存して後で呼ぶ Proc、例外
    let list = TodoList::new("home")?;
    // 保存して後で呼ぶ Proc（Fn + Send + Sync + 'static のクロージャ）。add と complete のたびに呼ばれる
    list.on_change(|event, item| {
        println!("change: {} {}", event, item.title()?);
        Ok(())
    })?;
    let milk = list.add("milk")?;
    list.add("bread")?;
    list.add("eggs")?;
    list.complete(milk.id()?)?;
    // ブロック（FnMut のクロージャ。外の変数を書き換えてよい）
    let mut seen = 0;
    let n = list.each_pending(|item| {
        println!("pending: #{} {}", item.id()?, item.title()?);
        seen += 1;
        Ok(())
    })?;
    println!("pending count: {}", n);
    // 同じ Ruby オブジェクトなので、complete の結果が milk からも見える
    println!("milk done?: {}", milk.is_done()?);
    match list.complete(99) {
        Ok(_) => println!("complete(99): unexpected ok"),
        Err(e) => println!("complete(99) raised {}: {}", e.class, e.message),
    }
    let titles = list.tasks()?.iter().map(|t| t.title()).collect::<Result<Vec<_>, _>>()?;
    println!("tasks: {}", titles.join(", "));
    assert_eq!(seen, n);

    // 複数スレッドから呼ぶ（ライブラリ内で直列化される）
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
