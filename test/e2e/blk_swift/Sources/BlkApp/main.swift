// e2e test for blocks (used up within the call) as Swift closures (test/e2e/blk_core).
// - Blocks are non-escaping closures and may mutate outer variables
// - An error thrown by a closure becomes a Ruby exception; the original is rethrown when the call fails
// - Reentrancy (calling the core from a closure, nested blocks) and objects kept after the block
import BlkCore

struct Stop: Error, CustomStringConvertible {
    let at: Int
    var description: String { "stopped at \(at)" }
}

do {
    var sum = 0
    var calls = 0
    let r = try Blk.eachN(n: 4) { i in
        sum += i
        calls += 1
    }
    print("each_n: ret=\(r) sum=\(sum) calls=\(calls)")
    print("map_sum: \(try Blk.mapSum(n: 4) { $0 * $0 })")
    print("pick: \(try Blk.pick(xs: ["a", "bb", "ccc"]) { $0.count > 1 })")
    print("render: \(try Blk.render(n: 3) { i, f in "\(i):\(f)" })")
    print("scale: \(try Blk.scale(x: 1.5) { $0 + 1.0 })")

    // An error thrown by a closure is rethrown as is
    calls = 0
    do {
        _ = try Blk.eachN(n: 5) { i in
            if i == 2 { throw Stop(at: i) }
            calls += 1
        }
    } catch let e as Stop {
        print("error: \(e), calls=\(calls)")
    }

    // Objects, reentrancy, nesting
    let bag = try Bag.build(n: 3) { "item\($0)" }
    var names: [String] = []
    var hits = 0
    var inner = 0
    var kept: Item?
    let r2 = try bag.eachItem { item in
        names.append(try item.name())
        hits += try item.hit()
        _ = try Blk.eachN(n: 3) { inner += $0 }
        kept = item
    }
    print("each_item: ret=\(r2) names=\(names) hits=\(hits) inner=\(inner)")
    // Object kept after the block
    print("kept: \(try kept!.name()) hit=\(try kept!.hit())")
    print("count_if: \(try bag.countIf(base: 2) { name, k in name.count + k > 6 })")
    // An inner call's exception (SpinelError) becomes the outer call's exception
    do {
        _ = try Blk.eachN(n: 1) { _ in
            _ = try Blk.eachN(n: 1) { _ in throw SpinelError(className: "KeyError", message: "inner") }
        }
    } catch {
        print("nested error: \(error)")
    }
    // SpinelError with a class name Ruby does not have
    do {
        _ = try Blk.eachN(n: 1) { _ in throw SpinelError(className: "NoSuchError", message: "custom") }
    } catch {
        print("unknown class: \(error)")
    }
    print("plain: \(try Blk.plain(n: 41))")
} catch {
    print("unexpected error: \(error)")
}
