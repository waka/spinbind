// e2e test for blocks (used up within the call) as Rust closures (test/e2e/blk_core).
// - Passing values and closure results; closures may borrow outer variables &mut (no 'static or Send needed)
// - An Err from a closure becomes a Ruby exception and the call's Err (? can forward core errors)
// - Reentrancy (calling the core from a closure, nested blocks) and cloning borrowed objects
// - A panic in a closure resumes after the call returns
use blk::{blk as b, Bag, Error};
use std::cell::RefCell;
use std::rc::Rc;

fn main() -> blk::Result<()> {
    let mut sum = 0;
    let mut calls = 0;
    let r = b::each_n(4, |i| {
        sum += i;
        calls += 1;
        Ok(())
    })?;
    println!("each_n: ret={} sum={} calls={}", r, sum, calls);
    println!("map_sum: {}", b::map_sum(4, |i| Ok(i * i))?);
    let picked = b::pick(&["a", "bb", "ccc"], |s| Ok(s.len() > 1))?;
    println!("pick: {:?}", picked);
    println!("render: {}", b::render(3, |i, f| Ok(format!("{}:{:.1}", i, f)))?);
    println!("scale: {:.1}", b::scale(1.5, |x| Ok(x + 1.0))?);

    // Err returned by a closure
    let mut calls = 0;
    let e = b::each_n(5, |i| {
        if i == 2 {
            return Err(Error { class: "ArgumentError".into(), message: "stopped by the host".into() });
        }
        calls += 1;
        Ok(())
    });
    println!("error: {:?}, calls={}", e.err().map(|e| e.to_string()), calls);

    // Objects, reentrancy, nesting. Non-Send values like Rc<RefCell<..>> can be captured
    let bag = Bag::build(3, |i| Ok(format!("item{}", i)))?;
    let names = Rc::new(RefCell::new(Vec::new()));
    let mut hits = 0;
    let mut inner = 0;
    let mut kept = None;
    let r = bag.each_item(|item| {
        names.borrow_mut().push(item.name()?);
        hits += item.hit()?;
        b::each_n(3, |i| {
            inner += i;
            Ok(())
        })?;
        kept = Some(item.clone());
        Ok(())
    })?;
    println!("each_item: ret={} names={:?} hits={} inner={}", r, names.borrow(), hits, inner);
    // Object kept (cloned) after the block
    let kept = kept.unwrap();
    println!("kept: {} hit={}", kept.name()?, kept.hit()?);
    println!("count_if: {}", bag.count_if(2, |name, k| Ok(name.len() as i64 + k > 6))?);
    // Forward a core error from the closure with ? (inner exception becomes the outer one)
    let e = b::each_n(1, |_| {
        b::each_n(1, |_| Err(Error { class: "KeyError".into(), message: "inner".into() }))?;
        Ok(())
    });
    println!("nested error: {:?}", e.err().map(|e| e.to_string()));
    // Err with a class name Ruby does not have
    let e = b::each_n(1, |_| Err(Error { class: "NoSuchError".into(), message: "custom".into() }));
    println!("unknown class: {:?}", e.err().map(|e| e.to_string()));

    // The panic resumes after the call returns; calls keep working afterwards
    // (intentional panic, so no message to stderr)
    let hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(|_| {}));
    let p = std::panic::catch_unwind(|| {
        let _ = b::map_sum(3, |i| if i == 1 { panic!("boom at {}", i) } else { Ok(i) });
    });
    std::panic::set_hook(hook);
    let msg = p.err().and_then(|p| p.downcast::<String>().ok()).map(|s| *s);
    println!("panic: {:?}", msg);
    println!("after panic: {}", b::map_sum(3, |i| Ok(i))?);
    println!("plain: {}", b::plain(41)?);
    Ok(())
}
