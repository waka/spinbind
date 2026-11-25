// e2e test for stored Procs as Rust closures (test/e2e/cb_core).
// - The core stores closures (Fn + Send + Sync + 'static) and calls them from later calls
// - An Err from a closure becomes the Err of the call that invoked it; a panic becomes RuntimeError
// - Reentrancy (calling the core from a closure), passing strings and objects
// - Closures are dropped when the core releases them (GC); ones still held at exit are not dropped
use cb::{bus, Button, Error, Item};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;

// Prints its name on drop, to see when a captured closure is released
struct Guard(&'static str);
impl Drop for Guard {
    fn drop(&mut self) {
        println!("released {}", self.0);
    }
}

fn handler(name: &'static str, sum: Arc<AtomicI64>) -> impl Fn(i64) -> cb::Result<()> + Send + Sync + 'static {
    let g = Guard(name);
    move |x| {
        // Capture the whole Guard, not just g.0 (edition 2021 captures per field)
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

    // Err returned by a closure
    println!("{:?}", bus::emit(99).err().map(|e| e.to_string()));

    // Closure with a return value, and reentrancy from inside it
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

    // Closure taking and returning a string
    let g = Guard("fmt");
    bus::set_fmt(move |s| {
        let _g = &g;
        Ok(format!("<{}>", s))
    })?;
    println!("format {}", bus::format("hi")?);

    // Closure taking an object (borrowed handle)
    let g = Guard("filter");
    bus::set_filter(move |it| {
        let _g = &g;
        Ok(it.name()?.starts_with('a'))
    })?;
    println!("count {}", bus::count(&["apple", "bob", "avocado"])?);

    // A panic becomes RuntimeError
    bus::set_fn(|x| if x < 0 { panic!("negative: {}", x) } else { Ok(x) })?;
    println!("{:?}", bus::apply(-1).err().map(|e| e.to_string()));
    println!("apply {}", bus::apply(2)?);

    // Nullable closure: Option<Box<dyn Fn>> (None needs no type annotation)
    let g = Guard("hook");
    bus::set_hook(Some(Box::new(move |s| {
        let g = &g;
        println!("{} got {}", g.0, s);
        Ok(())
    })))?;
    println!("fired {}", bus::fire_hook("x")?);
    bus::set_hook(None)?;
    println!("fired {}", bus::fire_hook("y")?);

    // Method returning a Proc: invoke with call, release with Drop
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
    // Proc returned by an instance method (captures self); still callable after the Item is dropped
    let greet = apple.greeter()?;
    drop(apple);
    println!("greeter {}", greet.call("hello")?);
    // The host's closure comes back as is, and is callable from another thread
    let g = Guard("keep");
    cb::maker::keep(move |x| {
        let _g = &g;
        Ok(x + 1)
    })?;
    let kept = cb::maker::kept()?;
    println!("kept {}", std::thread::spawn(move || kept.call(41)).join().unwrap()?);

    // Closure passed to new, and replacing it from an instance method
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

    // Dropped when the core releases it (click2, held by Button, stays)
    println!("cleared {}", bus::clear()?);
    drop(btn);
    bus::clear()?;
    println!("after button");

    // Closures still stored at exit are not dropped
    bus::on(handler("last", a.clone()))?;
    println!("exit");
    Ok(())
}
