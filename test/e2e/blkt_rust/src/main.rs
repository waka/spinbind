// スレッドを使うコアで、ブロックを Rust のクロージャで通す e2e テスト（test/e2e/blkt_core）。
// - クロージャは呼び出したスレッドで動く（Send でない Rc も閉じ込められる）
// - クロージャの中からコアを呼べる。さらにクロージャを渡して呼べる（入れ子）
// - 複数のスレッドから同時にクロージャを渡して呼べる
use blkt::blkt as b;
use std::cell::Cell;
use std::rc::Rc;
use std::thread;

fn run(base: i64, nest: bool) -> blkt::Result<(i64, bool, i64)> {
    let me = thread::current().id();
    let wrong = Rc::new(Cell::new(false));
    let mut inner = 0;
    let r = b::each_n(4, |i| {
        if thread::current().id() != me {
            wrong.set(true);
        }
        if nest {
            b::each_n(3, |j| {
                if thread::current().id() != me {
                    wrong.set(true);
                }
                inner += j;
                Ok(j)
            })?;
        }
        b::add(base, i)
    })?;
    Ok((r, wrong.get(), inner))
}

fn main() -> blkt::Result<()> {
    let (r, wrong, inner) = run(100, true)?;
    println!("each_n: {}, inner {}, block ran on the calling thread: {}", r, inner, if wrong { "no" } else { "yes" });
    let hs: Vec<_> = (0..4)
        .map(|t| {
            thread::spawn(move || -> bool {
                (0..200).all(|k| match run(t * 1000, k % 2 == 1) {
                    Ok((r, wrong, inner)) => r == t * 1000 * 4 + 6 && !wrong && inner == (k % 2) * 3 * 4,
                    Err(_) => false,
                })
            })
        })
        .collect();
    let ok = hs.into_iter().all(|h| h.join().unwrap());
    println!("hosts: {}", if ok { "ok" } else { "NG" });
    Ok(())
}
