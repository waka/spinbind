// Example app for the spinbind-generated Kotlin bindings (runs on the JVM)
import hogecore.Hoge
import hogecore.SpinelException
import hogecore.TodoList
import kotlin.concurrent.thread

fun main() {
    println("add: ${Hoge.add(40, 2)}")
    println("greet: ${Hoge.greet("Kotlin")}")
    println("find_index(9): ${Hoge.findIndex(listOf(5, 7, 9), 9)}")
    println("find_index(4): ${Hoge.findIndex(listOf(5, 7, 9), 4)}")
    println("half(7): ${Hoge.half(7)}")
    println("half(nil): ${Hoge.half(null)}")
    println("positive?(-3): ${Hoge.isPositive(-3)}")
    println("lengths: ${Hoge.lengths(listOf("a", "bcd", ""))}")
    println("lengths(utf-8): ${Hoge.lengths(listOf("日本語", "xy"))}")
    println("sum: ${Hoge.sum(listOf(0.5, 1.25, 2.0))}")
    println("sum(empty): ${Hoge.sum(listOf())}")
    val counts = Hoge.wordCount("b a b c b")
    println("word_count: ${counts.keys.sorted().map { "$it: ${counts[it]}" }}")
    try {
        println("check(0): ${Hoge.check(0)}")
    } catch (e: SpinelException) {
        println("check(0) raised ${e.className}: ${e.message}")
    }
    println("check(5): ${Hoge.check(5)}")

    // Todo list: classes and objects, blocks, stored Procs, exceptions
    TodoList("home").use { list ->
        // Stored Proc (a lambda), called on every add and complete
        list.onChange { event, item -> println("change: $event ${item.title()}") }
        val milk = list.add("milk")
        list.add("bread")
        list.add("eggs")
        list.complete(milk.id())
        // Block (trailing lambda; may mutate outer variables)
        var seen = 0L
        val n = list.eachPending { item ->
            println("pending: #${item.id()} ${item.title()}")
            seen += 1
        }
        println("pending count: $n")
        // Same Ruby object, so milk sees the result of complete
        println("milk done?: ${milk.isDone()}")
        try {
            list.complete(99)
        } catch (e: SpinelException) {
            println("complete(99) raised ${e.className}: ${e.message}")
        }
        println("tasks: ${list.tasks().joinToString(", ") { it.title() }}")
        check(seen == n)
    }

    // Calls from several threads (serialized inside the library)
    val ok = BooleanArray(4)
    (0 until 4).map { t ->
        thread { ok[t] = (0 until 2000).all { i -> Hoge.greet("w$t-$i") == "Hello, w$t-$i!" } }
    }.forEach { it.join() }
    println("threads: ${if (ok.all { it }) "ok" else "NG"}")
}
