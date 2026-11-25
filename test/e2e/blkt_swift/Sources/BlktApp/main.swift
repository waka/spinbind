// e2e test for blocks in a threaded core as Swift closures (test/e2e/blkt_core).
// - Closures run on the calling thread
// - A closure can call the core, and can pass another closure (nesting)
// - Several threads can pass closures at the same time
import Dispatch
import Foundation
import BlktCore

func run(_ base: Int, _ nest: Bool) throws -> (Int, Bool, Int) {
    let me = pthread_self()
    var wrong = false
    var inner = 0
    let r = try Blkt.eachN(n: 4) { i in
        if pthread_equal(pthread_self(), me) == 0 { wrong = true }
        if nest {
            _ = try Blkt.eachN(n: 3) { j in
                if pthread_equal(pthread_self(), me) == 0 { wrong = true }
                inner += j
                return j
            }
        }
        return try Blkt.add(a: base, b: i)
    }
    return (r, wrong, inner)
}

do {
    let (r, wrong, inner) = try run(100, true)
    print("each_n: \(r), inner \(inner), block ran on the calling thread: \(wrong ? "no" : "yes")")
    let ok = UnsafeMutablePointer<Int>.allocate(capacity: 4)
    DispatchQueue.concurrentPerform(iterations: 4) { t in
        var good = 1
        for k in 0..<200 {
            guard let (r, wrong, inner) = try? run(t * 1000, k % 2 == 1) else { good = 0; continue }
            if !(r == t * 1000 * 4 + 6 && !wrong && inner == (k % 2) * 3 * 4) { good = 0 }
        }
        ok[t] = good
    }
    print("hosts: \((0..<4).allSatisfy { ok[$0] == 1 } ? "ok" : "NG")")
} catch {
    print("unexpected error: \(error)")
}
