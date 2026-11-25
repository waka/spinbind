// e2e test for stored Procs as Swift closures (test/e2e/cb_core).
// - The core stores closures (@escaping @Sendable) and calls them from later calls
// - An error thrown by a closure becomes a SpinelError of the call that invoked it
// - Reentrancy (calling the core from a closure), passing strings and objects, nullables
// - Closures are freed when the core releases them (GC); ones still held at exit are not
// - Methods returning Procs: call like functions, released when the last reference goes away
import CbCore
import Dispatch

// Prints its name on deinit, to see when a captured closure is released
final class Guard: @unchecked Sendable {
    let name: String
    init(_ name: String) { self.name = name }
    deinit { print("released \(name)") }
}

final class Sum: @unchecked Sendable {
    var value = 0
}

struct Rejected: Error, CustomStringConvertible {
    var description: String { "rejected by the host" }
}

func handler(_ name: String, _ sum: Sum) -> @Sendable (Int) throws -> Void {
    let g = Guard(name)
    return { x in
        if x == 99 { throw SpinelError(className: "ArgumentError", message: "rejected by the host") }
        sum.value += x
        print("\(g.name) got \(x)")
    }
}

// Only the closure holds the Guard (a local variable would keep it alive after the core releases it)
func plusOne(_ name: String) -> @Sendable (Int) throws -> Int { let g = Guard(name); return { x in _ = g; return x + 1 } }
func reenter(_ name: String) -> @Sendable (Int) throws -> Void {
    let g = Guard(name)
    return { x in print("\(g.name) got \(x), apply gave \(try Bus.apply(x: x))") }
}
func angle(_ name: String) -> @Sendable (String) throws -> String { let g = Guard(name); return { s in _ = g; return "<\(s)>" } }
func startsWithA(_ name: String) -> @Sendable (Item) throws -> Bool { let g = Guard(name); return { it in _ = g; return try it.name().hasPrefix("a") } }
func hook(_ name: String) -> @Sendable (String) throws -> Void { let g = Guard(name); return { s in print("\(g.name) got \(s)") } }
func click(_ name: String) -> @Sendable (String, Int) throws -> Void {
    let g = Guard(name)
    return { label, n in print("\(g.name): \(label) clicked \(n)") }
}

func run() throws {
    let a = Sum(), b = Sum()
    _ = try Bus.on(handler: handler("a", a))
    print("handlers \(try Bus.on(handler: handler("b", b)))")
    _ = try Bus.emit(x: 3)
    _ = try Bus.emit(x: 4)
    print("sums \(a.value) \(b.value)")

    // Errors thrown by a closure (SpinelError keeps its class, others become RuntimeError)
    do { _ = try Bus.emit(x: 99) } catch { print("\(error)") }

    // Closure with a return value, and reentrancy from inside it
    try Bus.setFn(f: plusOne("fn"))
    print("apply \(try Bus.apply(x: 4))")
    _ = try Bus.on(handler: reenter("reenter"))
    _ = try Bus.emit(x: 5)

    // Closure taking and returning a string
    try Bus.setFmt(f: angle("fmt"))
    print("format \(try Bus.format(s: "hi"))")

    // Closure taking an object
    try Bus.setFilter(f: startsWithA("filter"))
    print("count \(try Bus.count(names: ["apple", "bob", "avocado"]))")

    // Swift errors become RuntimeError (type name: description)
    try Bus.setFn { x in if x < 0 { throw Rejected() }; return x }
    do { _ = try Bus.apply(x: -1) } catch { print("\(error)") }
    print("apply \(try Bus.apply(x: 2))")

    // Nullable closure
    try Bus.setHook(hook: hook("hook"))
    print("fired \(try Bus.fireHook(s: "x"))")
    try Bus.setHook(hook: nil)
    print("fired \(try Bus.fireHook(s: "y"))")

    // Method returning a Proc: call it like a function
    let add5 = try Maker.adder(n: 5)
    print("adder \(try add5(10))")
    let apple = try Item(name: "apple")
    print("labeler \(try Maker.labeler(prefix: "item:")(apple, 3))")
    let cnt = try Maker.counter()
    try cnt("abc")
    try cnt("de")
    print("counter \(try Maker.calls())")
    let may = try Maker.maybe(yes: true)
    let none = try Maker.maybe(yes: false)
    print("maybe \(try may!(4)), none is \(none == nil ? "nil" : "not nil")")
    // Proc returned by an instance method (captures self); callable from another thread
    let greet = try apple.greeter()
    let out = UnsafeMutablePointer<String>.allocate(capacity: 1)
    out.initialize(to: "")
    DispatchQueue.global().sync { out.pointee = (try? greet("hello")) ?? "error" }
    print("greeter \(out.pointee)")
    // The host's closure comes back as is
    try Maker.keep(f: plusOne("keep"))
    print("kept \(try Maker.kept()(41))")

    // Closure passed to new, and replacing it from an instance method
    let btn = try Button(label: "ok", onClick: click("click1"))
    _ = try btn.click()
    try btn.onClick(handler: click("click2"))
    _ = try btn.click()

    // Freed when the core releases it (click2, held by Button, stays)
    print("cleared \(try Bus.clear())")
    keepButton = btn
}

var keepButton: Button?

do {
    try run()
    keepButton = nil
    _ = try Bus.clear()
    print("after button")
    // Closures still stored at exit are not freed
    _ = try Bus.on(handler: handler("last", Sum()))
    print("exit")
} catch {
    print("unexpected error: \(error)")
}
