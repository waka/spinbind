// e2e test calling the threaded core (test/e2e/thr_core) from Rust.
// - Callable from several Rust threads at once (including handle clone / drop)
// - Calls keep going while a background Thread allocates heavily and triggers GC
// - Threads keep running after the call returns (including the one started in init)
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};
use thr::{thr as core, Tally};

const HOSTS: i64 = 4;
const CALLS: i64 = 20_000;
const CHURN: i64 = 300_000;

fn main() -> thr::Result<()> {
    let tally = Arc::new(Tally::new()?);

    // Start a background Thread and return at once
    println!("churn returned {}", core::churn(CHURN, &tally)?);

    let hs: Vec<_> = (0..HOSTS)
        .map(|t| {
            let tally = tally.clone();
            thread::spawn(move || {
                let id = t * 1_000_000;
                for i in 0..CALLS {
                    assert_eq!(core::add(i, id).unwrap(), i + id);
                    if i % 100 == 0 {
                        // Clone the handle, use it, and release it on drop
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

    // The Thread keeps running after the call returns and eventually finishes
    let deadline = Instant::now() + Duration::from_secs(60);
    while core::churned()? < CHURN {
        assert!(Instant::now() < deadline, "churn did not finish");
        thread::sleep(Duration::from_millis(5));
    }
    println!("churned {}", core::churned()?);
    println!("tally {}", tally.value()?);
    println!("gc ran: {}", if core::gc_count()? > 0 { "yes" } else { "no" });

    // The Thread started in init keeps running with no calls in flight
    let t0 = core::ticks()?;
    thread::sleep(Duration::from_millis(100));
    let t1 = core::ticks()?;
    println!("ticker advances: {}", if t1 > t0 { "yes" } else { "no" });

    // Exceptions come back unchanged
    match core::fail("boom") {
        Ok(_) => println!("unexpected ok"),
        Err(e) => println!("fail: {}: {}", e.class, e.message),
    }
    Ok(())
}
