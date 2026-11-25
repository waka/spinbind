// e2e test for passing objects from Kotlin
import objs.Basket
import objs.Item
import objs.Shop
import objs.SpinelException
import objs.TodoList
import kotlin.concurrent.thread

fun main() {
    val apple = Item("apple", 120)
    val pear = Item("pear", 90)
    println("name/price: ${apple.name()} ${apple.price()}")
    println("total: ${Shop.total(apple, pear)} ${Shop.total(apple, null)}")

    // sameObject is true when the same Ruby object comes back
    val cheap = Shop.cheapest(apple, pear)
    println("cheapest is pear: ${cheap.sameObject(pear)}")

    // State changes are visible through other references to the same object
    val alias = apple
    apple.discount(50)
    println("label via alias: ${Shop.label(alias)}")
    println("label(nil): ${Shop.label(null)}")

    val list = TodoList(3)
    println("empty? ${list.isEmpty()}")
    list.add("milk")
    list.add("bread")
    val other = TodoList(5)
    other.add("butter")
    val merged = list.merge(other)
    println("merged: ${merged.items()} cap=${merged.cap()}")
    println("find: ${merged.find("br")} ${merged.find("zz")}")

    list.add("eggs")
    try {
        list.add("jam")
        println("unexpected ok")
    } catch (e: SpinelException) {
        println("full: ${e.className}: ${e.message}")
    }

    // Create and drop many (Cleaner releases, GC collects); held references survive
    for (i in 0 until 100_000) Item("tmp-$i", i.toLong())
    Runtime.getRuntime().gc()
    println("pear still alive: ${pear.name()}")

    // close releases early; the object is unusable afterwards
    val gone = Item("gone", 1)
    gone.close()
    gone.close()
    try {
        gone.name()
        println("unexpected ok")
    } catch (e: IllegalStateException) {
        println("closed: ${e.message}")
    }

    // Usable from another thread
    val shared = TodoList(10_000)
    (0 until 4).map { t -> thread { for (i in 0 until 1000) shared.add("t$t-$i") } }.forEach { it.join() }
    println("threads: ${shared.items().size}")

    // Object arrays
    val bundle = Shop.bundle(3)
    println("bundle: ${bundle.size} items, sum ${Shop.sum(bundle)}")
    val cheaper = Shop.cheaper(listOf(bundle[0], bundle[2], apple), 25)
    println("cheaper: ${cheaper.size} items, first is bundle[0]: ${cheaper[0].sameObject(bundle[0])}")

    // Arrays via constructor and instance methods; temporary Items survive because Basket holds them
    val basket = Basket(listOf(Item("x", 5), Item("y", 50)))
    for (i in 0 until 100_000) Item("t-$i", i.toLong())
    Runtime.getRuntime().gc()
    val n = basket.addAll(listOf(Item("z", 7)))
    val names = basket.cheaperThan(10).map { it.name() }
    println("basket: $n items, cheaper_than(10): $names, items: ${basket.items().size}")

    // Hash with object values
    val cat = Shop.catalog(2)
    println("catalog: ${cat.size} entries ${cat.keys.sorted()}, hprice ${Shop.hprice(cat)}")
    println("pick(k1) is the same object: ${Shop.pick(cat, "k1")!!.sameObject(cat["k1"]!!)}")
    println("pick(zz): ${Shop.pick(mapOf("a" to apple), "zz") == null}")
    println("hcount: ${Shop.hcount(null)} ${Shop.hcount(mapOf("a" to apple, "b" to pear))}")
    println("caps: ${Shop.caps(mapOf("l" to list, "o" to other))}")
    val ids = Shop.idMap(2)
    println("id_map: ${ids.keys.sorted()}, id_total ${Shop.idTotal(ids)}")
    println("id_pick(20) is the same object: ${Shop.idPick(ids, 20)!!.sameObject(ids[20L]!!)}")
    println("id_count: ${Shop.idCount(null)} ${Shop.idCount(mapOf(1L to apple, 2L to pear))}")
    // Nullable object array
    println("opt_sum: ${Shop.optSum(listOf(apple, pear))} ${Shop.optSum(null)}")
    println("maybe_bundle: ${Shop.maybeBundle(-1)?.size} ${Shop.maybeBundle(2)?.size}")
    try {
        Shop.bigKey()
        println("big_key: unexpected ok")
    } catch (e: SpinelException) {
        println("big_key: ${e.className}")
    }
    val free = Item.free("gift")
    println("Item.free: ${free.name()} ${free.price()}")
}
