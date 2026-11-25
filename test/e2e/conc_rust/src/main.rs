// e2e test for concurrent (host calls run in parallel) from Rust (test/e2e/conc_core).
// Timings vary by machine, so stdout gets only verdicts (actual times go to stderr)
use conc_core::conc as c;
use conc_core::Counter;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

fn main() {
    println!("add: {}", c::add(40, 2).unwrap());

    // Other calls finish during a slow call (and exceptions do not get mixed up)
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

    // Concurrent slow calls overlap (serially 16 x 200 ms takes at least 3.2 s, so less means overlap)
    let t0 = Instant::now();
    let hs: Vec<_> = (0..16).map(|_| thread::spawn(|| c::work(200).unwrap())).collect();
    hs.into_iter().for_each(|h| {
        h.join().unwrap();
    });
    let el = t0.elapsed();
    eprintln!("16 x work(200): {:?}", el);
    println!("16 slow calls overlapped: {}", if el < Duration::from_millis(3000) { "yes" } else { "no" });

    // Blocks run on the calling thread and can call the core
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

    // Shared object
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

    // Procs: called within a call, they run on the calling thread; from a core Thread, on some other thread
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
