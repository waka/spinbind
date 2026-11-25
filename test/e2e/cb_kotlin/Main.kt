// e2e test for stored Procs as Kotlin lambdas (test/e2e/cb_core).
// - The core stores lambdas and calls them from later calls
// - A throw from a lambda becomes a SpinelException of the call that invoked it
// - Reentrancy (calling the core from a lambda), passing strings and objects, nullables
// - When the core releases a lambda (GC), its reference is dropped and the JVM GC collects it
// - Methods returning Procs: call like functions, release with close() or GC
import cb.Bus
import cb.Button
import cb.Item
import cb.Maker
import cb.SpinelException
import java.lang.ref.Cleaner
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.thread

// Records its name when collected, to see when a captured lambda is released
val cleaner: Cleaner = Cleaner.create()
val released: MutableSet<String> = ConcurrentHashMap.newKeySet()
class Guard(val name: String)
fun guard(name: String): Guard {
    val g = Guard(name)
    cleaner.register(g) { released.add(name) }
    return g
}

// Nudges GC until all names are collected, then prints them (ART's System.gc() may not GC, so use Runtime.gc())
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

// Only the lambda holds the Guard (a local variable would keep it alive after the core releases it)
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

    // Throws from a lambda (SpinelException keeps its class, others become RuntimeError)
    try { Bus.emit(99) } catch (e: SpinelException) { println("${e.className}: ${e.message}") }

    // Lambda with a return value, and reentrancy from inside it
    Bus.setFn(plusOne("fn"))
    println("apply ${Bus.apply(4)}")
    Bus.on(reenter("reenter"))
    Bus.emit(5)

    // Lambda taking and returning a string
    Bus.setFmt(angle("fmt"))
    println("format ${Bus.format("hi")}")

    // Lambda taking an object
    Bus.setFilter(startsWithA("filter"))
    println("count ${Bus.count(listOf("apple", "bob", "avocado"))}")

    // Kotlin exceptions become RuntimeError (class name: message)
    Bus.setFn { x -> if (x < 0) throw Rejected(); x }
    try { Bus.apply(-1) } catch (e: SpinelException) { println("${e.className}: ${e.message}") }
    println("apply ${Bus.apply(2)}")

    // Nullable lambda
    Bus.setHook(hook("hook"))
    println("fired ${Bus.fireHook("x")}")
    Bus.setHook(null)
    println("fired ${Bus.fireHook("y")}")

    // Method returning a Proc: call it like a function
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
    // Proc returned by an instance method (captures self); callable from another thread
    val greet = apple.greeter()
    var out = ""
    thread { out = try { greet("hello") } catch (e: SpinelException) { "error" } }.join()
    println("greeter $out")
    // A released Proc cannot be called
    add5.close()
    try { add5(1) } catch (e: IllegalStateException) { println("closed: ${e.message}") }
    // The host's lambda comes back as is
    Maker.keep(plusOne("keep"))
    println("kept ${Maker.kept()(41)}")

    // Lambda passed to new, and replacing it from an instance method
    val btn = Button("ok", click("click1"))
    btn.click()
    btn.onClick(click("click2"))
    btn.click()

    // Collected when the core releases it (click2, held by Button, stays)
    println("cleared ${Bus.clear()}")
    keepButton = btn
}

fun main() {
    run()
    waitReleased(listOf("a", "b", "fn", "reenter", "fmt", "filter", "hook", "click1"))
    println("click2 kept: ${"click2" !in released}")
    // Closing Button lets the next core GC collect Button and click2
    keepButton?.close()
    keepButton = null
    Bus.clear()
    waitReleased(listOf("click2"))
    // Lambdas still stored at exit may simply be left
    Bus.on(handler("last", Sum()))
    println("exit")
}
