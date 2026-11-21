// スレッドを使うコア（test/e2e/thr_core）を Rust から呼ぶ e2e テスト。
// - 複数の Rust スレッドから同時に呼べる（ハンドルの clone / drop も含む）
// - 裏の Thread が割り当てを繰り返して GC を起こしている間も、呼び出しが止まらない
// - 呼び出しから戻った後も Thread が動き続ける（init で起こした Thread も）
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};
use thr::{thr as core, Tally};

const HOSTS: i64 = 4;
const CALLS: i64 = 20_000;
const CHURN: i64 = 300_000;

fn main() -> thr::Result<()> {
    let tally = Arc::new(Tally::new()?);

    // 裏の Thread を起こしてすぐ戻る
    println!("churn returned {}", core::churn(CHURN, &tally)?);

    let hs: Vec<_> = (0..HOSTS)
        .map(|t| {
            let tally = tally.clone();
            thread::spawn(move || {
                let id = t * 1_000_000;
                for i in 0..CALLS {
                    assert_eq!(core::add(i, id).unwrap(), i + id);
                    if i % 100 == 0 {
                        // ハンドルを複製して使い、drop で手放す
                        let h = (*tally).clone();
                        h.bump(1).unwrap();
                    }
                }
            })
        })
        .collect();
    for h in hs {
        h.join().unwrap();
    }
    println!("hosts: {} threads x {} calls ok", HOSTS, CALLS);

    // 呼び出しから戻った後も Thread が動き続け、いずれ終わる
    let deadline = Instant::now() + Duration::from_secs(60);
    while core::churned()? < CHURN {
        assert!(Instant::now() < deadline, "churn did not finish");
        thread::sleep(Duration::from_millis(5));
    }
    println!("churned {}", core::churned()?);
    println!("tally {}", tally.value()?);
    println!("gc ran: {}", if core::gc_count()? > 0 { "yes" } else { "no" });

    // init で起こした Thread は、呼び出しが無い間も動いている
    let t0 = core::ticks()?;
    thread::sleep(Duration::from_millis(100));
    let t1 = core::ticks()?;
    println!("ticker advances: {}", if t1 > t0 { "yes" } else { "no" });

    // 例外はそのまま返る
    match core::fail("boom") {
        Ok(_) => println!("unexpected ok"),
        Err(e) => println!("fail: {}: {}", e.class, e.message),
    }
    Ok(())
}
