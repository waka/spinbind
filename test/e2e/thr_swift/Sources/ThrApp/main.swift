// スレッドを使うコア（test/e2e/thr_core）を Swift から呼ぶ e2e テスト。
// - 複数のスレッドから同時に呼べる（オブジェクトの参照の複製と解放も含む）
// - 裏の Thread が割り当てを繰り返して GC を起こしている間も、呼び出しが止まらない
// - 呼び出しから戻った後も Thread が動き続ける（init で起こした Thread も）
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
                // 参照を複製して使い、手放す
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
