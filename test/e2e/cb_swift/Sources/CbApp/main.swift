// 保存して後で呼ぶ Proc を Swift のクロージャで通す e2e テスト（test/e2e/cb_core）。
// - クロージャ（@escaping @Sendable）はコアが保存し、後の呼び出しの中から呼ばれる
// - クロージャが投げたエラーは、クロージャを呼んだ呼び出しの SpinelError になる
// - 再入（クロージャの中からコアを呼ぶ）、文字列・オブジェクトの受け渡し、nil 許容
// - コアが手放すと（GC で回収されると）クロージャが解放される。終了時に残っているものは解放されない
// - Proc を返すメソッド: 関数のように呼び、最後の参照が無くなると手放す
import CbCore
import Dispatch

// 解放されたら名前を出す（クロージャに閉じ込めて、いつ解放されたかを見る）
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

// Guard をクロージャだけに持たせる（ローカル変数に残すと、コアが手放しても解放されない）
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

    // クロージャが投げたエラー（SpinelError はそのクラス、それ以外は RuntimeError）
    do { _ = try Bus.emit(x: 99) } catch { print("\(error)") }

    // 戻り値のあるクロージャと、クロージャの中からの再入
    try Bus.setFn(f: plusOne("fn"))
    print("apply \(try Bus.apply(x: 4))")
    _ = try Bus.on(handler: reenter("reenter"))
    _ = try Bus.emit(x: 5)

    // 文字列を受け取って返すクロージャ
    try Bus.setFmt(f: angle("fmt"))
    print("format \(try Bus.format(s: "hi"))")

    // オブジェクトを受け取るクロージャ
    try Bus.setFilter(f: startsWithA("filter"))
    print("count \(try Bus.count(names: ["apple", "bob", "avocado"]))")

    // Swift のエラーは RuntimeError（型名: 説明）になる
    try Bus.setFn { x in if x < 0 { throw Rejected() }; return x }
    do { _ = try Bus.apply(x: -1) } catch { print("\(error)") }
    print("apply \(try Bus.apply(x: 2))")

    // nil 許容のクロージャ
    try Bus.setHook(hook: hook("hook"))
    print("fired \(try Bus.fireHook(s: "x"))")
    try Bus.setHook(hook: nil)
    print("fired \(try Bus.fireHook(s: "y"))")

    // Proc を返すメソッド: 関数のように呼ぶ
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
    // インスタンスメソッドが返す Proc（self を閉じ込める）。別のスレッドからも呼べる
    let greet = try apple.greeter()
    let out = UnsafeMutablePointer<String>.allocate(capacity: 1)
    out.initialize(to: "")
    DispatchQueue.global().sync { out.pointee = (try? greet("hello")) ?? "error" }
    print("greeter \(out.pointee)")
    // ホストが渡したクロージャがそのまま返ってくる
    try Maker.keep(f: plusOne("keep"))
    print("kept \(try Maker.kept()(41))")

    // new で渡したクロージャと、インスタンスメソッドでの差し替え
    let btn = try Button(label: "ok", onClick: click("click1"))
    _ = try btn.click()
    try btn.onClick(handler: click("click2"))
    _ = try btn.click()

    // コアが手放すと解放される（Button が持つ click2 は残る）
    print("cleared \(try Bus.clear())")
    keepButton = btn
}

var keepButton: Button?

do {
    try run()
    keepButton = nil
    _ = try Bus.clear()
    print("after button")
    // 終了時にまだ保存されているクロージャは解放されない
    _ = try Bus.on(handler: handler("last", Sum()))
    print("exit")
} catch {
    print("unexpected error: \(error)")
}
