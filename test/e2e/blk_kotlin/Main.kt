// ブロック（呼び出しの中で使い切るもの）を Kotlin のラムダで通す e2e テスト（test/e2e/blk_core）。
// - ブロックはラムダ。外の変数をそのまま書き換えてよい
// - ラムダが投げたものは Ruby の例外になり、呼び出しが失敗したら元のものが投げ直される
// - 再入（ラムダの中からコアを呼ぶ。ブロックの入れ子も）と、ブロックの外へ持ち出したオブジェクト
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

    // ラムダが投げたもの: 元のものがそのまま投げ直される
    calls = 0
    try {
        Blk.eachN(5) { i ->
            if (i == 2L) throw Stop(i)
            calls += 1
        }
    } catch (e: Stop) {
        println("error: ${e.message}, calls=$calls")
    }

    // オブジェクト・再入・入れ子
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
    // ブロックの外に持ち出したオブジェクト
    println("kept: ${kept!!.name()} hit=${kept!!.hit()}")
    println("count_if: ${bag.countIf(2) { name, k -> name.length + k > 6 }}")
    // 中の呼び出しの例外（SpinelException）が外の呼び出しの例外になる
    try {
        Blk.eachN(1) { Blk.eachN(1) { throw SpinelException("KeyError", "inner") } }
    } catch (e: SpinelException) {
        println("nested error: ${e.className}: ${e.message}")
    }
    // Ruby に無いクラス名の SpinelException
    try {
        Blk.eachN(1) { throw SpinelException("NoSuchError", "custom") }
    } catch (e: SpinelException) {
        println("unknown class: ${e.className}: ${e.message}")
    }
    println("plain: ${Blk.plain(41)}")
}
