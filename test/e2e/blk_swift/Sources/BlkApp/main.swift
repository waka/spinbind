// ブロック（呼び出しの中で使い切るもの）を Swift のクロージャで通す e2e テスト（test/e2e/blk_core）。
// - ブロックはエスケープしないクロージャ。外の変数をそのまま書き換えてよい
// - クロージャが投げたエラーは Ruby の例外になり、呼び出しが失敗したら元のエラーが投げ直される
// - 再入（クロージャの中からコアを呼ぶ。ブロックの入れ子も）と、ブロックの外へ持ち出したオブジェクト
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

    // クロージャが投げたエラー: 元のエラーがそのまま投げ直される
    calls = 0
    do {
        _ = try Blk.eachN(n: 5) { i in
            if i == 2 { throw Stop(at: i) }
            calls += 1
        }
    } catch let e as Stop {
        print("error: \(e), calls=\(calls)")
    }

    // オブジェクト・再入・入れ子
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
    // ブロックの外に持ち出したオブジェクト
    print("kept: \(try kept!.name()) hit=\(try kept!.hit())")
    print("count_if: \(try bag.countIf(base: 2) { name, k in name.count + k > 6 })")
    // 中の呼び出しの例外（SpinelError）が外の呼び出しの例外になる
    do {
        _ = try Blk.eachN(n: 1) { _ in
            _ = try Blk.eachN(n: 1) { _ in throw SpinelError(className: "KeyError", message: "inner") }
        }
    } catch {
        print("nested error: \(error)")
    }
    // Ruby に無いクラス名の SpinelError
    do {
        _ = try Blk.eachN(n: 1) { _ in throw SpinelError(className: "NoSuchError", message: "custom") }
    } catch {
        print("unknown class: \(error)")
    }
    print("plain: \(try Blk.plain(n: 41))")
} catch {
    print("unexpected error: \(error)")
}
