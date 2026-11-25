// e2e test for stored Procs in a threaded core as Rust closures (test/e2e/cbt_core).
// - Called within a host call, a closure runs on the calling thread
// - Called from a core Thread, it runs on that Thread (not a host thread) and can call the core
// - The closure is dropped when the core releases it
use cbt::cbt as c;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;
use std::thread::ThreadId;

#[derive(Default)]
struct Counts {
    on_main: AtomicI64,
    off_main: AtomicI64,
    sum: AtomicI64,
}

struct Guard(Arc<AtomicI64>);
impl Drop for Guard {
    fn drop(&mut self) {
        self.0.fetch_add(1, Ordering::SeqCst);
    }
}

fn handler(main: ThreadId, k: Arc<Counts>, released: Arc<AtomicI64>) -> impl Fn(i64) -> cbt::Result<()> + Send + Sync + 'static {
    let g = Guard(released);
    move |x| {
        let _g = &g;
        if std::thread::current().id() == main {
            k.on_main.fetch_add(1, Ordering::SeqCst);
        } else {
            k.off_main.fetch_add(1, Ordering::SeqCst);
        }
        // Calling the core from here is an ordinary call, even on a core Thread
        k.sum.fetch_add(c::add(x, 100)?, Ordering::SeqCst);
        Ok(())
    }
}

fn main() -> cbt::Result<()> {
    let main = std::thread::current().id();
    let released = Arc::new(AtomicI64::new(0));
    let a = Arc::new(Counts::default());
    let b = Arc::new(Counts::default());
    c::on(handler(main, a.clone(), released.clone()))?;
    println!("handlers {}", c::on(handler(main, b.clone(), released.clone()))?);
    let show = |k: &Counts| format!("main {} other {}", k.on_main.load(Ordering::SeqCst), k.off_main.load(Ordering::SeqCst));

    c::emit(1)?;
    println!("emit: a {}, b {}", show(&a), show(&b));

    for _ in 0..5 {
        c::emit_async(10)?;
    }
    let mut done = 0;
    for _ in 0..20000 {
        done = c::finished()?;
        if done >= 5 {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(1));
    }
    println!("emit_async: finished {}, a {}, b {}", done, show(&a), show(&b));
    println!("sums {} {}", a.sum.load(Ordering::SeqCst), b.sum.load(Ordering::SeqCst));

    c::clear()?;
    c::add(0, 0)?;
    println!("released {}", released.load(Ordering::SeqCst));
    Ok(())
}
