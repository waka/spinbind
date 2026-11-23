// concurrent（ホストからの呼び出しを並行に実行する）を Swift から確かめる e2e テスト（test/e2e/conc_core）。
// 時間は環境で変わるので、標準出力には判定だけを出す（実際の時間は標準エラー）
import ConcCore
import Dispatch
import Foundation

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    func update(_ f: (inout T) -> Void) { lock.lock(); f(&v); lock.unlock() }
    var value: T { lock.lock(); defer { lock.unlock() }; return v }
}

func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

// async 版: 2 つの遅い呼び出しを async let で同時に待つ（1 本ずつなら必ず 600 ms 以上かかる）、オブジェクトのメソッド、例外
// （トップレベルを async の文脈にすると、同期版の呼び出しにも await が要るようになるので、関数に分ける）
@available(macOS 10.15, iOS 13.0, *)
func asyncChecks() async throws -> String {
    let t = now()
    async let a = Conc.work(ms: 300)
    async let b = Conc.work(ms: 300)
    let (x, y) = try await (a, b)
    let el = now() - t
    err("2 x async work(300): \(Int(el)) ms")
    let counter = try Counter()
    let v = try await counter.add(k: 5)
    var cls = "none"
    do { _ = try await Conc.boom(x: 1) } catch let e as SpinelError { cls = e.className }
    return "async: two slow calls overlapped \(el < 590 && x == 300 && y == 300 ? "yes" : "no"), counter \(v), error \(cls)"
}
func err(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

do {
    print("add: \(try Conc.add(a: 40, b: 2))")

    // 遅い呼び出しの最中に、ほかの呼び出しが先に終わる（例外も混ざらない）
    let t0 = now()
    let slowDone = Box(0.0)
    let fast = Box([(Double, Int)]())
    let g = DispatchGroup()
    DispatchQueue.global().async(group: g) {
        _ = try? Conc.work(ms: 1500)
        slowDone.update { $0 = now() - t0 }
    }
    Thread.sleep(forTimeInterval: 0.02)
    for id in 1...3 {
        DispatchQueue.global().async(group: g) {
            var bad = 0
            for i in 0..<100 {
                if (try? Conc.add(a: id, b: i)) != id + i { bad += 1 }
                let x = id * 1000 + i
                do {
                    let v = try Conc.boom(x: x)
                    if x % 2 == 1 || v != x { bad += 1 }
                } catch let e as SpinelError {
                    if !(x % 2 == 1 && e.className == "ArgumentError" && e.message == "boom \(x)") { bad += 1 }
                } catch {
                    bad += 1
                }
            }
            let t = now() - t0
            fast.update { $0.append((t, bad)) }
        }
    }
    g.wait()
    err("slow \(Int(slowDone.value)) ms, fast \(fast.value.map { Int($0.0) }) ms")
    let before = fast.value.allSatisfy { $0.0 < slowDone.value }
    print("fast calls finished during the slow one: \(before ? "yes" : "no"), mismatches \(fast.value.reduce(0) { $0 + $1.1 })")

    // 同時の遅い呼び出しが重なって進む（1 本ずつなら必ず 3.2 秒以上かかるので、それより短ければ重なっている。concurrentPerform は同時に動かすのを CPU の数までに絞るので、スレッドを直接作る）
    let t1 = now()
    let g16 = DispatchGroup()
    for _ in 0..<16 {
        g16.enter()
        Thread { _ = try? Conc.work(ms: 200); g16.leave() }.start()
    }
    g16.wait()
    let el = now() - t1
    err("16 x work(200): \(Int(el)) ms")
    print("16 slow calls overlapped: \(el < 3000 ? "yes" : "no")")

    // ブロックは呼び出したスレッドで動き、中からコアを呼べる
    let bad = Box(0)
    DispatchQueue.concurrentPerform(iterations: 4) { _ in
        let me = pthread_self()
        for _ in 0..<20 {
            var wrong = 0
            let r = try? Conc.mapSum(n: 10) { i in
                if pthread_equal(pthread_self(), me) == 0 { wrong += 1 }
                return try Conc.add(a: i * i, b: 0)
            }
            if r != 285 || wrong != 0 { bad.update { $0 += 1 } }
        }
    }
    print("blocks on the calling threads with nested calls: \(bad.value == 0 ? "ok" : "NG")")

    // 共有するオブジェクト
    let counter = try Counter()
    DispatchQueue.concurrentPerform(iterations: 4) { _ in
        for _ in 0..<1000 { _ = try? counter.add(k: 1) }
    }
    print("shared counter: \(try counter.value())")

    // Proc: 呼び出しの中なら呼び出したスレッド、コアの Thread からならそれ以外のスレッド
    let mainThread = pthread_self()
    let counts = Box((0, 0, 0))
    _ = try Conc.on { x in
        let v = try Conc.add(a: x, b: 0)
        let onMain = pthread_equal(pthread_self(), mainThread) != 0
        counts.update { $0 = (onMain ? $0.0 + 1 : $0.0, onMain ? $0.1 : $0.1 + 1, $0.2 + v) }
    }
    _ = try Conc.emit(x: 5)
    _ = try Conc.emitLater(ms: 30, x: 7)
    for _ in 0..<2000 {
        if try Conc.fired() >= 1 { break }
        Thread.sleep(forTimeInterval: 0.001)
    }
    let c = counts.value
    print("procs: on the calling thread \(c.0), from a core thread \(c.1), sum \(c.2)")

    if #available(macOS 10.15, iOS 13.0, *) {
        let sem = DispatchSemaphore(value: 0)
        let line = Box("")
        Task {
            do { line.update { $0 = "" }; let s = try await asyncChecks(); line.update { $0 = s } } catch { line.update { $0 = "async: unexpected error \(error)" } }
            sem.signal()
        }
        sem.wait()
        print(line.value)
    }
} catch {
    print("unexpected error: \(error)")
}
