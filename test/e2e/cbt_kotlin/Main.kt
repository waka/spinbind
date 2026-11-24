// スレッドを使うコアで、保存して後で呼ぶ Proc を Kotlin のラムダで通す e2e テスト（test/e2e/cbt_core）。
// - ホストの呼び出しの中で呼ばれたラムダは、呼び出したスレッドで動く
// - コアの Thread から呼ばれたラムダは、その Thread（JVM につないだもの）で動き、中からコアを呼べる
// - コアが手放すと、ラムダへの参照が外れて JVM の GC で回収される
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
        // 中からコアを呼ぶ（コアの Thread の上からでも、ふつうの呼び出しになる）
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
