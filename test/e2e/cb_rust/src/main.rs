// 保存して後で呼ぶ Proc を Rust のクロージャで通す e2e テスト（test/e2e/cb_core）。
// - クロージャはコアが保存し、後の呼び出しの中から呼ばれる（Fn + Send + Sync + 'static）
// - クロージャが返した Err は、クロージャを呼んだ呼び出しの Err になる。panic は RuntimeError になる
// - 再入（クロージャの中からコアを呼ぶ）、文字列・オブジェクトの受け渡し
// - コアが手放すと（GC で回収されると）クロージャが drop される。終了時に残っているものは drop されない
use cb::{bus, Button, Error, Item};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;

// drop されたら名前を出す（クロージャに閉じ込めて、いつ解放されたかを見る）
struct Guard(&'static str);
impl Drop for Guard {
    fn drop(&mut self) {
        println!("released {}", self.0);
    }
}

fn handler(name: &'static str, sum: Arc<AtomicI64>) -> impl Fn(i64) -> cb::Result<()> + Send + Sync + 'static {
    let g = Guard(name);
    move |x| {
        // g.0 だけでなく Guard ごとクロージャに取り込む（edition 2021 はフィールド単位で取り込む）
        let g = &g;
        if x == 99 {
            return Err(Error { class: "ArgumentError".into(), message: "rejected by the host".into() });
        }
        sum.fetch_add(x, Ordering::SeqCst);
        println!("{} got {}", g.0, x);
        Ok(())
    }
}

fn main() -> cb::Result<()> {
    std::panic::set_hook(Box::new(|_| {}));
    let a = Arc::new(AtomicI64::new(0));
    let b = Arc::new(AtomicI64::new(0));
    bus::on(handler("a", a.clone()))?;
    println!("handlers {}", bus::on(handler("b", b.clone()))?);
    bus::emit(3)?;
    bus::emit(4)?;
    println!("sums {} {}", a.load(Ordering::SeqCst), b.load(Ordering::SeqCst));

    // クロージャが返した Err
    println!("{:?}", bus::emit(99).err().map(|e| e.to_string()));

    // 戻り値のあるクロージャと、クロージャの中からの再入
    let g = Guard("fn");
    bus::set_fn(move |x| {
        let _g = &g;
        Ok(x + 1)
    })?;
    println!("apply {}", bus::apply(4)?);
    let g = Guard("reenter");
    bus::on(move |x| {
        let g = &g;
        println!("{} got {}, apply gave {}", g.0, x, bus::apply(x)?);
        Ok(())
    })?;
    bus::emit(5)?;

    // 文字列を受け取って返すクロージャ
    let g = Guard("fmt");
    bus::set_fmt(move |s| {
        let _g = &g;
        Ok(format!("<{}>", s))
    })?;
    println!("format {}", bus::format("hi")?);

    // オブジェクトを受け取るクロージャ（借りたハンドル）
    let g = Guard("filter");
    bus::set_filter(move |it| {
        let _g = &g;
        Ok(it.name()?.starts_with('a'))
    })?;
    println!("count {}", bus::count(&["apple", "bob", "avocado"])?);

    // panic は RuntimeError になる
    bus::set_fn(|x| if x < 0 { panic!("negative: {}", x) } else { Ok(x) })?;
    println!("{:?}", bus::apply(-1).err().map(|e| e.to_string()));
    println!("apply {}", bus::apply(2)?);

    // nil 許容のクロージャ: Option<Box<dyn Fn>>（None に型注釈は要らない）
    let g = Guard("hook");
    bus::set_hook(Some(Box::new(move |s| {
        let g = &g;
        println!("{} got {}", g.0, s);
        Ok(())
    })))?;
    println!("fired {}", bus::fire_hook("x")?);
    bus::set_hook(None)?;
    println!("fired {}", bus::fire_hook("y")?);

    // Proc を返すメソッド: call で呼び、Drop で手放す
    let add5 = cb::maker::adder(5)?;
    println!("adder {}", add5.call(10)?);
    let apple = Item::new("apple")?;
    println!("labeler {}", cb::maker::labeler("item:")?.call(&apple, 3)?);
    let cnt = cb::maker::counter()?;
    cnt.call("abc")?;
    cnt.call("de")?;
    println!("counter {}", cb::maker::calls()?);
    let may = cb::maker::maybe(true)?;
    let none = cb::maker::maybe(false)?;
    println!("maybe {}, none is {}", may.map_or(Ok(-1), |p| p.call(4))?, if none.is_none() { "nil" } else { "not nil" });
    // インスタンスメソッドが返す Proc（self を閉じ込める）。Item を手放した後も呼べる
    let greet = apple.greeter()?;
    drop(apple);
    println!("greeter {}", greet.call("hello")?);
    // ホストが渡したクロージャがそのまま返ってくる。別のスレッドへ送っても呼べる
    let g = Guard("keep");
    cb::maker::keep(move |x| {
        let _g = &g;
        Ok(x + 1)
    })?;
    let kept = cb::maker::kept()?;
    println!("kept {}", std::thread::spawn(move || kept.call(41)).join().unwrap()?);

    // new で渡したクロージャと、インスタンスメソッドでの差し替え
    let g = Guard("click1");
    let btn = Button::new("ok", move |label, n| {
        let g = &g;
        println!("{}: {} clicked {}", g.0, label, n);
        Ok(())
    })?;
    btn.click()?;
    let g = Guard("click2");
    btn.on_click(move |label, n| {
        let g = &g;
        println!("{}: {} clicked {}", g.0, label, n);
        Ok(())
    })?;
    btn.click()?;

    // コアが手放すと drop される（Button が持つ click2 は残る）
    println!("cleared {}", bus::clear()?);
    drop(btn);
    bus::clear()?;
    println!("after button");

    // 終了時にまだ保存されているクロージャは drop されない
    bus::on(handler("last", a.clone()))?;
    println!("exit");
    Ok(())
}
