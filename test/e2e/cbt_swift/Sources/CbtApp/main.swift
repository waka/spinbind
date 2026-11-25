// e2e test for stored Procs in a threaded core as Swift closures (test/e2e/cbt_core).
// - Called within a host call, a closure runs on the calling thread
// - Called from a core Thread, it runs on that Thread (not a host thread) and can call the core
// - The closure is freed when the core releases it
import Foundation
import CbtCore

final class Counts: @unchecked Sendable {
    private let lock = NSLock()
    private var onMain = 0, offMain = 0, sum = 0
    func hit(main: Bool, add: Int) {
        lock.lock(); defer { lock.unlock() }
        if main { onMain += 1 } else { offMain += 1 }
        sum += add
    }
    var show: String { lock.lock(); defer { lock.unlock() }; return "main \(onMain) other \(offMain)" }
    var total: Int { lock.lock(); defer { lock.unlock() }; return sum }
}

final class Released: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func add() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}

final class Guard: @unchecked Sendable {
    let r: Released
    init(_ r: Released) { self.r = r }
    deinit { r.add() }
}

let mainThread = pthread_self()

func handler(_ k: Counts, _ r: Released) -> @Sendable (Int) throws -> Void {
    let g = Guard(r)
    return { x in
        _ = g
        // Calling the core from here is an ordinary call, even on a core Thread
        k.hit(main: pthread_equal(pthread_self(), mainThread) != 0, add: try Cbt.add(a: x, b: 100))
    }
}

do {
    let released = Released()
    let a = Counts(), b = Counts()
    _ = try Cbt.on(handler: handler(a, released))
    print("handlers \(try Cbt.on(handler: handler(b, released)))")

    _ = try Cbt.emit(x: 1)
    print("emit: a \(a.show), b \(b.show)")

    for _ in 0..<5 { _ = try Cbt.emitAsync(x: 10) }
    var done = 0
    for _ in 0..<20000 {
        done = try Cbt.finished()
        if done >= 5 { break }
        Thread.sleep(forTimeInterval: 0.001)
    }
    print("emit_async: finished \(done), a \(a.show), b \(b.show)")
    print("sums \(a.total) \(b.total)")

    _ = try Cbt.clear()
    _ = try Cbt.add(a: 0, b: 0)
    print("released \(released.value)")
} catch {
    print("unexpected error: \(error)")
}
