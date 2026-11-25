// e2e test for passing objects from Swift
import Dispatch
import ObjsCore

do {
    let apple = try Item(name: "apple", price: 120)
    let pear = try Item(name: "pear", price: 90)
    print("name/price: \(try apple.name()) \(try apple.price())")
    print("total: \(try Shop.total(a: apple, b: pear)) \(try Shop.total(a: apple, b: nil))")

    // sameObject is true when the same Ruby object comes back
    let cheap = try Shop.cheapest(a: apple, b: pear)
    print("cheapest is pear: \(cheap.sameObject(pear))")

    // State changes are visible through other references to the same object
    let alias = apple
    try apple.discount(pct: 50)
    print("label via alias: \(try Shop.label(i: alias))")
    print("label(nil): \(try Shop.label(i: nil))")

    let list = try TodoList(cap: 3)
    print("empty? \(try list.isEmpty())")
    _ = try list.add(title: "milk")
    _ = try list.add(title: "bread")
    let other = try TodoList(cap: 5)
    _ = try other.add(title: "butter")
    let merged = try list.merge(other: other)
    print("merged: \(try merged.items()) cap=\(try merged.cap())")
    print("find: \(String(describing: try merged.find(prefix: "br"))) \(String(describing: try merged.find(prefix: "zz")))")

    _ = try list.add(title: "eggs")
    do {
        _ = try list.add(title: "jam")
        print("unexpected ok")
    } catch let e as SpinelError {
        print("full: \(e)")
    }

    // Create and drop many (deinit releases, GC collects); held references survive
    for i in 0..<100_000 { _ = try Item(name: "tmp-\(i)", price: i) }
    print("pear still alive: \(try pear.name())")

    // Usable from another thread
    let shared = try TodoList(cap: 10_000)
    DispatchQueue.concurrentPerform(iterations: 4) { t in
        for i in 0..<1000 { _ = try! shared.add(title: "t\(t)-\(i)") }
    }
    print("threads: \(try shared.items().count)")

    // Object arrays
    let bundle = try Shop.bundle(n: 3)
    print("bundle: \(bundle.count) items, sum \(try Shop.sum(items: bundle))")
    let cheaper = try Shop.cheaper(items: [bundle[0], bundle[2], apple], limit: 25)
    print("cheaper: \(cheaper.count) items, first is bundle[0]: \(cheaper[0].sameObject(bundle[0]))")

    // Arrays via constructor and instance methods; temporary Items survive because Basket holds them
    let basket = try Basket(items: [try Item(name: "x", price: 5), try Item(name: "y", price: 50)])
    for i in 0..<100_000 { _ = try Item(name: "t-\(i)", price: i) }
    let n = try basket.addAll(more: [try Item(name: "z", price: 7)])
    let names = try basket.cheaperThan(limit: 10).map { try $0.name() }
    print("basket: \(n) items, cheaper_than(10): \(names), items: \(try basket.items().count)")

    // Hash with object values
    let cat = try Shop.catalog(n: 2)
    print("catalog: \(cat.count) entries \(cat.keys.sorted()), hprice \(try Shop.hprice(h: cat))")
    print("pick(k1) is the same object: \(try Shop.pick(h: cat, key: "k1")!.sameObject(cat["k1"]!))")
    print("pick(zz): \(try Shop.pick(h: ["a": apple], key: "zz") == nil)")
    print("hcount: \(try Shop.hcount(h: nil)) \(try Shop.hcount(h: ["a": apple, "b": pear]))")
    print("caps: \(try Shop.caps(h: ["l": list, "o": other]))")
    let ids = try Shop.idMap(n: 2)
    print("id_map: \(ids.keys.sorted()), id_total \(try Shop.idTotal(h: ids))")
    print("id_pick(20) is the same object: \(try Shop.idPick(h: ids, k: 20)!.sameObject(ids[20]!))")
    print("id_count: \(try Shop.idCount(h: nil)) \(try Shop.idCount(h: [1: apple, 2: pear]))")
    // Nullable object array
    print("opt_sum: \(try Shop.optSum(items: [apple, pear])) \(try Shop.optSum(items: nil))")
    print("maybe_bundle: \(String(describing: try Shop.maybeBundle(n: -1)?.count)) \(String(describing: try Shop.maybeBundle(n: 2)?.count))")
    do {
        _ = try Shop.bigKey()
        print("big_key: unexpected ok")
    } catch let e as SpinelError {
        print("big_key: \(e.className)")
    }
    let free = try Item.free(name: "gift")
    print("Item.free: \(try free.name()) \(try free.price())")
} catch {
    print("unexpected error: \(error)")
}
