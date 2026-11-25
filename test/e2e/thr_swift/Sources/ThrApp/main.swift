// e2e test calling the threaded core (test/e2e/thr_core) from Swift.
// - Callable from several threads at once (including copying and releasing object references)
// - Calls keep going while a background Thread allocates heavily and triggers GC
// - Threads keep running after the call returns (including the one started in init)
import Dispatch
import Foundation
import ThrCore

let hosts = 4
let calls = 20_000
let churn = 300_000

do {
    let tally = try Tally()
    print("churn returned \(try Thr.churn(n: churn, tally: tally))")

    let ok = UnsafeMutablePointer<Int>.allocate(capacity: hosts)
    DispatchQueue.concurrentPerform(iterations: hosts) { t in
        var good = 1
        let id = t * 1_000_000
        for i in 0..<calls {
            if (try? Thr.add(a: i, b: id)) != i + id { good = 0 }
            if i % 100 == 0 {
                // Copy the reference, use it, and release it
                let h: Tally? = tally
                if (try? h!.bump(k: 1)) == nil { good = 0 }
            }
        }
        ok[t] = good
    }
    print("hosts: \(hosts) threads x \(calls) calls \((0..<hosts).allSatisfy { ok[$0] == 1 } ? "ok" : "NG")")

    let deadline = Date().addingTimeInterval(60)
    while try Thr.churned() < churn {
        if Date() > deadline { print("churn did not finish"); break }
        Thread.sleep(forTimeInterval: 0.005)
    }
    print("churned \(try Thr.churned())")
    print("tally \(try tally.value())")
    print("gc ran: \(try Thr.gcCount() > 0 ? "yes" : "no")")

    let t0 = try Thr.ticks()
    Thread.sleep(forTimeInterval: 0.1)
    let t1 = try Thr.ticks()
    print("ticker advances: \(t1 > t0 ? "yes" : "no")")

    do {
        _ = try Thr.fail(msg: "boom")
        print("unexpected ok")
    } catch {
        print("fail: \(error)")
    }
} catch {
    print("unexpected error: \(error)")
}
