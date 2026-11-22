// spinbind が生成した Swift バインディングの動作確認用アプリ
import Dispatch
import HogeCore

do {
    print("add: \(try Hoge.add(a: 40, b: 2))")
    print("greet: \(try Hoge.greet(name: "Swift"))")
    print("find_index(9): \(String(describing: try Hoge.findIndex(list: [5, 7, 9], v: 9)))")
    print("find_index(4): \(String(describing: try Hoge.findIndex(list: [5, 7, 9], v: 4)))")
    print("half(7): \(String(describing: try Hoge.half(n: 7)))")
    print("half(nil): \(String(describing: try Hoge.half(n: nil)))")
    print("positive?(-3): \(try Hoge.isPositive(n: -3))")
    print("lengths: \(try Hoge.lengths(words: ["a", "bcd", ""]))")
    print("lengths(utf-8): \(try Hoge.lengths(words: ["日本語", "xy"]))")
    print("sum: \(try Hoge.sum(xs: [0.5, 1.25, 2.0]))")
    print("sum(empty): \(try Hoge.sum(xs: []))")
    let counts = try Hoge.wordCount(text: "b a b c b")
    print("word_count: \(counts.keys.sorted().map { "\($0): \(counts[$0]!)" })")
    do {
        print("check(0): \(try Hoge.check(n: 0))")
    } catch let e as SpinelError {
        print("check(0) raised \(e.className): \(e.message)")
    }
    print("check(5): \(try Hoge.check(n: 5))")

    // 複数スレッドから呼ぶ（ライブラリ内で直列化される）
    let ok = UnsafeMutablePointer<Bool>.allocate(capacity: 4)
    DispatchQueue.concurrentPerform(iterations: 4) { t in
        ok[t] = (0..<2000).allSatisfy { i in (try? Hoge.greet(name: "w\(t)-\(i)")) == "Hello, w\(t)-\(i)!" }
    }
    print("threads: \((0..<4).allSatisfy { ok[$0] } ? "ok" : "NG")")
} catch {
    print("unexpected error: \(error)")
}
