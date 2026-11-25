// e2e test for blocks in a threaded core as Kotlin lambdas (test/e2e/blkt_core).
// - Lambdas run on the calling thread
// - A lambda can call the core, and can pass another lambda (nesting)
// - Several threads can pass lambdas at the same time
import blkt.Blkt
import kotlin.concurrent.thread

data class Run(val r: Long, val wrong: Boolean, val inner: Long)

fun run(base: Long, nest: Boolean): Run {
    val me = Thread.currentThread()
    var wrong = false
    var inner = 0L
    val r = Blkt.eachN(4) { i ->
        if (Thread.currentThread() !== me) wrong = true
        if (nest) {
            Blkt.eachN(3) { j ->
                if (Thread.currentThread() !== me) wrong = true
                inner += j
                j
            }
        }
        Blkt.add(base, i)
    }
    return Run(r, wrong, inner)
}

fun main() {
    val (r, wrong, inner) = run(100, true)
    println("each_n: $r, inner $inner, block ran on the calling thread: ${if (wrong) "no" else "yes"}")
    val ok = BooleanArray(4)
    (0 until 4).map { t ->
        thread {
            var good = true
            for (k in 0 until 200) {
                val x = try { run(t * 1000L, k % 2 == 1) } catch (e: Exception) { good = false; continue }
                if (!(x.r == t * 1000L * 4 + 6 && !x.wrong && x.inner == (k % 2) * 3L * 4)) good = false
            }
            ok[t] = good
        }
    }.forEach { it.join() }
    println("hosts: ${if (ok.all { it }) "ok" else "NG"}")
}
