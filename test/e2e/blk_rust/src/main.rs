// ブロック（呼び出しの中で使い切るもの）を Rust のクロージャで通す e2e テスト（test/e2e/blk_core）。
// - 値の受け渡しとクロージャの戻り値。クロージャは外の変数を &mut で借りてよい（'static も Send も要らない）
// - クロージャが返した Err は Ruby の例外になり、呼び出しの Err になる（? でコアのエラーをそのまま返せる）
// - 再入（クロージャの中からコアを呼ぶ。ブロックの入れ子も）と、借りたオブジェクトの clone
// - クロージャの中の panic は、呼び出しから戻った後に再開される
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

    // クロージャが返した Err
    let mut calls = 0;
    let e = b::each_n(5, |i| {
        if i == 2 {
            return Err(Error { class: "ArgumentError".into(), message: "stopped by the host".into() });
        }
        calls += 1;
        Ok(())
    });
    println!("error: {:?}, calls={}", e.err().map(|e| e.to_string()), calls);

    // オブジェクト・再入・入れ子。Rc<RefCell<..>>（Send でない値）も閉じ込められる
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
    // ブロックの外に持ち出した（clone した）オブジェクト
    let kept = kept.unwrap();
    println!("kept: {} hit={}", kept.name()?, kept.hit()?);
    println!("count_if: {}", bag.count_if(2, |name, k| Ok(name.len() as i64 + k > 6))?);
    // コアのエラーを ? でクロージャから返す（中の呼び出しの例外が外の呼び出しの例外になる）
    let e = b::each_n(1, |_| {
        b::each_n(1, |_| Err(Error { class: "KeyError".into(), message: "inner".into() }))?;
        Ok(())
    });
    println!("nested error: {:?}", e.err().map(|e| e.to_string()));
    // Ruby に無いクラス名の Err
    let e = b::each_n(1, |_| Err(Error { class: "NoSuchError".into(), message: "custom".into() }));
    println!("unknown class: {:?}", e.err().map(|e| e.to_string()));

    // panic は呼び出しから戻った後に再開される。その後も普通に呼べる
    // （意図した panic なので、標準エラーへのメッセージは出さない）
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
