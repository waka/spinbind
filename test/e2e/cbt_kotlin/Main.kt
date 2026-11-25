// e2e test for stored Procs in a threaded core as Kotlin lambdas (test/e2e/cbt_core).
// - Called within a host call, a lambda runs on the calling thread
// - Called from a core Thread, it runs on that Thread (attached to the JVM) and can call the core
// - When the core releases it, the reference is dropped and the JVM GC collects it
import cbt.Cbt
import java.lang.ref.Cleaner
import java.util.concurrent.atomic.AtomicInteger

class Counts {
    private var onMain = 0
    private var offMain = 0
    private var sum = 0L

    @Synchronized fun hit(main: Boolean, add: Long) {
        if (main) onMain += 1 else offMain += 1
        sum += add
    }

    @Synchronized fun show(): String = "main $onMain other $offMain"

    @Synchronized fun total(): Long = sum
}

val cleaner: Cleaner = Cleaner.create()
val released = AtomicInteger(0)
val mainThread: Thread = Thread.currentThread()

fun handler(k: Counts): (Long) -> Unit {
    val g = Any()
    cleaner.register(g) { released.incrementAndGet() }
    return { x ->
        g.hashCode()
        // Calling the core from here is an ordinary call, even on a core Thread
        k.hit(Thread.currentThread() === mainThread, Cbt.add(x, 100))
    }
}

fun main() {
    val a = Counts()
    val b = Counts()
    Cbt.on(handler(a))
    println("handlers ${Cbt.on(handler(b))}")

    Cbt.emit(1)
    println("emit: a ${a.show()}, b ${b.show()}")

    repeat(5) { Cbt.emitAsync(10) }
    var done = 0L
    for (i in 0 until 20000) {
        done = Cbt.finished()
        if (done >= 5) break
        Thread.sleep(1)
    }
    println("emit_async: finished $done, a ${a.show()}, b ${b.show()}")
    println("sums ${a.total()} ${b.total()}")

    Cbt.clear()
    Cbt.add(0, 0)
    val deadline = System.currentTimeMillis() + 30_000
    while (released.get() < 2 && System.currentTimeMillis() < deadline) {
        Runtime.getRuntime().gc()
        Thread.sleep(10)
    }
    println("released ${released.get()}")
}
