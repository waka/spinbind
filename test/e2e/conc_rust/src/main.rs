// concurrent（ホストからの呼び出しを並行に実行する）を Rust から確かめる e2e テスト（test/e2e/conc_core）。
// 時間は環境で変わるので、標準出力には判定だけを出す（実際の時間は標準エラー）
use conc_core::conc as c;
use conc_core::Counter;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

fn main() {
    println!("add: {}", c::add(40, 2).unwrap());

    // 遅い呼び出しの最中に、ほかの呼び出しが先に終わる（例外も混ざらない）
    let t0 = Instant::now();
    let slow = thread::spawn(move || {
        c::work(1500).unwrap();
        t0.elapsed()
    });
    thread::sleep(Duration::from_millis(20));
    let fast: Vec<_> = (1..=3i64)
        .map(|id| {
            thread::spawn(move || {
                let mut bad = 0;
                for i in 0..100i64 {
                    if c::add(id, i).unwrap() != id + i {
                        bad += 1;
                    }
                    let x = id * 1000 + i;
                    match c::boom(x) {
                        Ok(v) if x % 2 == 0 && v == x => {}
                        Err(e) if x % 2 == 1 && e.class == "ArgumentError" && e.message == format!("boom {}", x) => {}
                        _ => bad += 1,
                    }
                }
                (t0.elapsed(), bad)
            })
        })
        .collect();
    let fast: Vec<_> = fast.into_iter().map(|h| h.join().unwrap()).collect();
    let slow = slow.join().unwrap();
    eprintln!("slow {:?}, fast {:?}", slow, fast.iter().map(|f| f.0).collect::<Vec<_>>());
    let before = fast.iter().all(|f| f.0 < slow);
    println!(
        "fast calls finished during the slow one: {}, mismatches {}",
        if before { "yes" } else { "no" },
        fast.iter().map(|f| f.1).sum::<i32>()
    );

    // 同時の遅い呼び出しが重なって進む（1 本ずつなら 16 x 200 ms で必ず 3.2 秒以上かかるので、それより短ければ重なっている）
    let t0 = Instant::now();
    let hs: Vec<_> = (0..16).map(|_| thread::spawn(|| c::work(200).unwrap())).collect();
    hs.into_iter().for_each(|h| {
        h.join().unwrap();
    });
    let el = t0.elapsed();
    eprintln!("16 x work(200): {:?}", el);
    println!("16 slow calls overlapped: {}", if el < Duration::from_millis(3000) { "yes" } else { "no" });

    // ブロックは呼び出したスレッドで動き、中からコアを呼べる
    let hs: Vec<_> = (0..4)
        .map(|_| {
            thread::spawn(|| {
                let me = thread::current().id();
                (0..20).all(|_| {
                    let mut wrong = 0;
                    let r = c::map_sum(10, |i| {
                        if thread::current().id() != me {
                            wrong += 1;
                        }
                        c::add(i * i, 0)
                    });
                    r.map(|v| v == 285).unwrap_or(false) && wrong == 0
                })
            })
        })
        .collect();
    let ok = hs.into_iter().all(|h| h.join().unwrap());
    println!("blocks on the calling threads with nested calls: {}", if ok { "ok" } else { "NG" });

    // 共有するオブジェクト
    let counter = Arc::new(Counter::new().unwrap());
    let hs: Vec<_> = (0..4)
        .map(|_| {
            let k = Arc::clone(&counter);
            thread::spawn(move || {
                for _ in 0..1000 {
                    k.add(1).unwrap();
                }
            })
        })
        .collect();
    hs.into_iter().for_each(|h| h.join().unwrap());
    println!("shared counter: {}", counter.value().unwrap());

    // Proc: 呼び出しの中なら呼び出したスレッド、コアの Thread からならそれ以外のスレッド
    let main_id = thread::current().id();
    let counts = Arc::new(Mutex::new((0, 0)));
    let sum = Arc::new(AtomicI64::new(0));
    let (k, s) = (Arc::clone(&counts), Arc::clone(&sum));
    c::on(move |x| {
        let mut g = k.lock().unwrap();
        if thread::current().id() == main_id {
            g.0 += 1;
        } else {
            g.1 += 1;
        }
        s.fetch_add(c::add(x, 0)?, Ordering::SeqCst);
        Ok(())
    })
    .unwrap();
    c::emit(5).unwrap();
    c::emit_later(30, 7).unwrap();
    for _ in 0..2000 {
        if c::fired().unwrap() >= 1 {
            break;
        }
        thread::sleep(Duration::from_millis(1));
    }
    let g = counts.lock().unwrap();
    println!("procs: on the calling thread {}, from a core thread {}, sum {}", g.0, g.1, sum.load(Ordering::SeqCst));
}
