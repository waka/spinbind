// e2e test covering every combination of types from Kotlin
import kinds.Kinds
import kinds.SpinelException

fun show(v: String?): String = if (v == null) "null" else "\"$v\""
fun <K : Comparable<K>, V> sorted(d: Map<K, V>): String = d.keys.sorted().joinToString(", ", "[", "]") { "$it: ${d[it]}" }

fun main() {
    println("flip: ${Kinds.flip(true)}")
    println("echo_opt: ${show(Kinds.echoOpt("x"))} ${show(Kinds.echoOpt(""))} ${show(Kinds.echoOpt(null))}")
    println("count_opt: ${Kinds.countOpt(listOf(1, 2))} ${Kinds.countOpt(listOf())} ${Kinds.countOpt(null)}")
    println("upcase_all: ${Kinds.upcaseAll(listOf("ab", "", "ß"))}")
    println("doubles: ${Kinds.doubles(listOf(1.5, -2.0))}")
    println("hsum: ${Kinds.hsum(mapOf("a" to 2L, "b" to 5L))}")
    println("swap: ${sorted(Kinds.swap(mapOf("k1" to "v1", "k2" to "v2")))}")
    println("squares: ${sorted(Kinds.squares(mapOf(1L to 3L, 2L to -4L)))}")
    println("tag: ${sorted(Kinds.tag(mapOf(1L to "a", 2L to "b")))}")
    println("hsum_opt: ${Kinds.hsumOpt(mapOf("a" to 1L, "b" to 2L))} ${Kinds.hsumOpt(null)}")
    println("count_strs: ${Kinds.countStrs(listOf("a", "b", "c"))} ${Kinds.countStrs(null)}")
    println("or_zero: ${Kinds.orZero(2.5)} ${Kinds.orZero(null)}")
    println("bumped(before): ${Kinds.bumped()}")
    Kinds.bump()
    Kinds.bump()
    println("bumped(after): ${Kinds.bumped()}")
    println("split_opt: ${Kinds.splitOpt("a,b")} ${Kinds.splitOpt("")}")
    println("counts_opt: ${Kinds.countsOpt(3)} ${Kinds.countsOpt(-1)}")
    try {
        println("binary: unexpected ok ${Kinds.binary()}")
    } catch (e: SpinelException) {
        println("binary: ${e.className}")
    }
    println("nil_elem: ${Kinds.nilElem()}")
    try {
        println("bad_key: unexpected ok ${Kinds.badKey()}")
    } catch (e: SpinelException) {
        println("bad_key: ${e.className}")
    }
    // Works even when parameter names clash with generated-code internals
    println("shadow: ${Kinds.shadow(7, "ab", listOf("x", "y", "z"))}")
    // Strings containing NUL round-trip unchanged
    println("nul: ${Kinds.echoOpt("a\u0000b")!!.encodeToByteArray().size}")
}
