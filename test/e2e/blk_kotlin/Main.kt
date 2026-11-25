// e2e test for blocks (used up within the call) as Kotlin lambdas (test/e2e/blk_core).
// - Lambdas may mutate outer variables
// - A throw from a lambda becomes a Ruby exception; the original is rethrown when the call fails
// - Reentrancy (calling the core from a lambda, nested blocks) and objects kept after the block
import blk.Bag
import blk.Blk
import blk.Item
import blk.SpinelException

class Stop(val at: Long) : Exception("stopped at $at")

fun main() {
    var sum = 0L
    var calls = 0
    val r = Blk.eachN(4) { i ->
        sum += i
        calls += 1
    }
    println("each_n: ret=$r sum=$sum calls=$calls")
    println("map_sum: ${Blk.mapSum(4) { it * it }}")
    println("pick: ${Blk.pick(listOf("a", "bb", "ccc")) { it.length > 1 }}")
    println("render: ${Blk.render(3) { i, f -> "$i:$f" }}")
    println("scale: ${Blk.scale(1.5) { it + 1.0 }}")

    // A throw from a lambda is rethrown as is
    calls = 0
    try {
        Blk.eachN(5) { i ->
            if (i == 2L) throw Stop(i)
            calls += 1
        }
    } catch (e: Stop) {
        println("error: ${e.message}, calls=$calls")
    }

    // Objects, reentrancy, nesting
    val bag = Bag.build(3) { "item$it" }
    val names = mutableListOf<String>()
    var hits = 0L
    var inner = 0L
    var kept: Item? = null
    val r2 = bag.eachItem { item ->
        names.add(item.name())
        hits += item.hit()
        Blk.eachN(3) { inner += it }
        kept = item
    }
    println("each_item: ret=$r2 names=$names hits=$hits inner=$inner")
    // Object kept after the block
    println("kept: ${kept!!.name()} hit=${kept!!.hit()}")
    println("count_if: ${bag.countIf(2) { name, k -> name.length + k > 6 }}")
    // An inner call's exception (SpinelException) becomes the outer call's exception
    try {
        Blk.eachN(1) { Blk.eachN(1) { throw SpinelException("KeyError", "inner") } }
    } catch (e: SpinelException) {
        println("nested error: ${e.className}: ${e.message}")
    }
    // SpinelException with a class name Ruby does not have
    try {
        Blk.eachN(1) { throw SpinelException("NoSuchError", "custom") }
    } catch (e: SpinelException) {
        println("unknown class: ${e.className}: ${e.message}")
    }
    println("plain: ${Blk.plain(41)}")
}
