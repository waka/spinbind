// 保存して後で呼ぶ Proc を Kotlin のラムダで通す e2e テスト（test/e2e/cb_core）。
// - ラムダはコアが保存し、後の呼び出しの中から呼ばれる
// - ラムダが投げたものは、ラムダを呼んだ呼び出しの SpinelException になる
// - 再入（ラムダの中からコアを呼ぶ）、文字列・オブジェクトの受け渡し、nil 許容
// - コアが手放すと（GC で回収されると）ラムダへの参照が外れ、JVM の GC で回収される
// - Proc を返すメソッド: 関数のように呼び、close() か GC で手放す
import cb.Bus
import cb.Button
import cb.Item
import cb.Maker
import cb.SpinelException
import java.lang.ref.Cleaner
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.thread

// 回収されたら名前を記録する（ラムダに閉じ込めて、いつ回収されたかを見る）
val cleaner: Cleaner = Cleaner.create()
val released: MutableSet<String> = ConcurrentHashMap.newKeySet()
class Guard(val name: String)
fun guard(name: String): Guard {
    val g = Guard(name)
    cleaner.register(g) { released.add(name) }
    return g
}

// names が全部回収されるまで GC を促して待ち、回収されたものを出す（ART の System.gc() は GC しないことがあるので Runtime.gc() を使う）
fun waitReleased(names: List<String>) {
    val deadline = System.currentTimeMillis() + 30_000
    while (!released.containsAll(names) && System.currentTimeMillis() < deadline) {
        Runtime.getRuntime().gc()
        Thread.sleep(10)
    }
    println("released ${names.filter { it in released }.sorted()}")
}

class Sum { @Volatile var value = 0L }
class Rejected : Exception("rejected by the host")

fun handler(name: String, sum: Sum): (Long) -> Unit {
    val g = guard(name)
    return { x ->
        if (x == 99L) throw SpinelException("ArgumentError", "rejected by the host")
        sum.value += x
        println("${g.name} got $x")
    }
}

// Guard をラムダだけに持たせる（ローカル変数に残すと、コアが手放しても回収されない）
fun plusOne(name: String): (Long) -> Long { val g = guard(name); return { x -> g.name; x + 1 } }
fun reenter(name: String): (Long) -> Unit { val g = guard(name); return { x -> println("${g.name} got $x, apply gave ${Bus.apply(x)}") } }
fun angle(name: String): (String) -> String { val g = guard(name); return { s -> g.name; "<$s>" } }
fun startsWithA(name: String): (Item) -> Boolean { val g = guard(name); return { it -> g.name; it.name().startsWith("a") } }
fun hook(name: String): (String) -> Unit { val g = guard(name); return { s -> println("${g.name} got $s") } }
fun click(name: String): (String, Long) -> Unit { val g = guard(name); return { label, n -> println("${g.name}: $label clicked $n") } }

var keepButton: Button? = null

fun run() {
    val a = Sum()
    val b = Sum()
    Bus.on(handler("a", a))
    println("handlers ${Bus.on(handler("b", b))}")
    Bus.emit(3)
    Bus.emit(4)
    println("sums ${a.value} ${b.value}")

    // ラムダが投げたもの（SpinelException はそのクラス、それ以外は RuntimeError）
    try { Bus.emit(99) } catch (e: SpinelException) { println("${e.className}: ${e.message}") }

    // 戻り値のあるラムダと、ラムダの中からの再入
    Bus.setFn(plusOne("fn"))
    println("apply ${Bus.apply(4)}")
    Bus.on(reenter("reenter"))
    Bus.emit(5)

    // 文字列を受け取って返すラムダ
    Bus.setFmt(angle("fmt"))
    println("format ${Bus.format("hi")}")

    // オブジェクトを受け取るラムダ
    Bus.setFilter(startsWithA("filter"))
    println("count ${Bus.count(listOf("apple", "bob", "avocado"))}")

    // Kotlin の例外は RuntimeError（クラス名: メッセージ）になる
    Bus.setFn { x -> if (x < 0) throw Rejected(); x }
    try { Bus.apply(-1) } catch (e: SpinelException) { println("${e.className}: ${e.message}") }
    println("apply ${Bus.apply(2)}")

    // nil 許容のラムダ
    Bus.setHook(hook("hook"))
    println("fired ${Bus.fireHook("x")}")
    Bus.setHook(null)
    println("fired ${Bus.fireHook("y")}")

    // Proc を返すメソッド: 関数のように呼ぶ
    val add5 = Maker.adder(5)
    println("adder ${add5(10)}")
    val apple = Item("apple")
    println("labeler ${Maker.labeler("item:")(apple, 3)}")
    val cnt = Maker.counter()
    cnt("abc")
    cnt("de")
    println("counter ${Maker.calls()}")
    val may = Maker.maybe(true)
    val none = Maker.maybe(false)
    println("maybe ${may!!(4)}, none is ${if (none == null) "null" else "not null"}")
    // インスタンスメソッドが返す Proc（self を閉じ込める）。別のスレッドからも呼べる
    val greet = apple.greeter()
    var out = ""
    thread { out = try { greet("hello") } catch (e: SpinelException) { "error" } }.join()
    println("greeter $out")
    // 手放した Proc は呼べない
    add5.close()
    try { add5(1) } catch (e: IllegalStateException) { println("closed: ${e.message}") }
    // ホストが渡したラムダがそのまま返ってくる
    Maker.keep(plusOne("keep"))
    println("kept ${Maker.kept()(41)}")

    // new で渡したラムダと、インスタンスメソッドでの差し替え
    val btn = Button("ok", click("click1"))
    btn.click()
    btn.onClick(click("click2"))
    btn.click()

    // コアが手放すと回収される（Button が持つ click2 は残る）
    println("cleared ${Bus.clear()}")
    keepButton = btn
}

fun main() {
    run()
    waitReleased(listOf("a", "b", "fn", "reenter", "fmt", "filter", "hook", "click1"))
    println("click2 kept: ${"click2" !in released}")
    // Button を close() で手放すと、次のコアの GC で Button と click2 が回収される
    keepButton?.close()
    keepButton = null
    Bus.clear()
    waitReleased(listOf("click2"))
    // 終了時にまだ保存されているラムダは、そのまま終わってよい
    Bus.on(handler("last", Sum()))
    println("exit")
}
