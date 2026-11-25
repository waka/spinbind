// e2e test calling the threaded core (test/e2e/thr_core) from Kotlin.
// - Callable from several threads at once (including copying and releasing object references)
// - Calls keep going while a background Thread allocates heavily and triggers GC
// - Threads keep running after the call returns (including the one started in init)
import thr.SpinelException
import thr.Tally
import thr.Thr
import kotlin.concurrent.thread

const val HOSTS = 4
const val CALLS = 20_000
const val CHURN = 300_000L

fun main() {
    val tally = Tally()
    println("churn returned ${Thr.churn(CHURN, tally)}")

    val ok = BooleanArray(HOSTS)
    (0 until HOSTS).map { t ->
        thread {
            var good = true
            val id = t * 1_000_000L
            for (i in 0 until CALLS) {
                if (Thr.add(i.toLong(), id) != i + id) good = false
                if (i % 100 == 0) {
                    try { tally.bump(1) } catch (e: SpinelException) { good = false }
                }
            }
            ok[t] = good
        }
    }.forEach { it.join() }
    println("hosts: $HOSTS threads x $CALLS calls ${if (ok.all { it }) "ok" else "NG"}")

    val deadline = System.currentTimeMillis() + 60_000
    while (Thr.churned() < CHURN) {
        if (System.currentTimeMillis() > deadline) { println("churn did not finish"); break }
        Thread.sleep(5)
    }
    println("churned ${Thr.churned()}")
    println("tally ${tally.value()}")
    println("gc ran: ${if (Thr.gcCount() > 0) "yes" else "no"}")

    val t0 = Thr.ticks()
    Thread.sleep(100)
    val t1 = Thr.ticks()
    println("ticker advances: ${if (t1 > t0) "yes" else "no"}")

    try {
        Thr.fail("boom")
        println("unexpected ok")
    } catch (e: SpinelException) {
        println("fail: ${e.className}: ${e.message}")
    }
}
