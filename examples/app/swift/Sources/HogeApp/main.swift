// Example app for the spinbind-generated Swift bindings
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

    // Todo list: classes and objects, blocks, stored Procs, exceptions
    let list = try TodoList(name: "home")
    // Stored Proc (an @escaping @Sendable closure), called on every add and complete
    try list.onChange { event, item in print("change: \(event) \(try item.title())") }
    let milk = try list.add(title: "milk")
    _ = try list.add(title: "bread")
    _ = try list.add(title: "eggs")
    _ = try list.complete(id: try milk.id())
    // Block (non-escaping closure; may mutate outer variables)
    var seen = 0
    let n = try list.eachPending { item in
        print("pending: #\(try item.id()) \(try item.title())")
        seen += 1
    }
    print("pending count: \(n)")
    // Same Ruby object, so milk sees the result of complete
    print("milk done?: \(try milk.isDone())")
    do {
        _ = try list.complete(id: 99)
    } catch let e as SpinelError {
        print("complete(99) raised \(e.className): \(e.message)")
    }
    print("tasks: \(try list.tasks().map { try $0.title() }.joined(separator: ", "))")
    precondition(seen == n)

    // Calls from several threads (serialized inside the library)
    let ok = UnsafeMutablePointer<Bool>.allocate(capacity: 4)
    DispatchQueue.concurrentPerform(iterations: 4) { t in
        ok[t] = (0..<2000).allSatisfy { i in (try? Hoge.greet(name: "w\(t)-\(i)")) == "Hello, w\(t)-\(i)!" }
    }
    print("threads: \((0..<4).allSatisfy { ok[$0] } ? "ok" : "NG")")
} catch {
    print("unexpected error: \(error)")
}
