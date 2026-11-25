// e2e test covering every combination of types from Swift
import KindsCore

func show(_ v: String?) -> String { v.map { "\"\($0)\"" } ?? "nil" }
func sorted<V>(_ d: [String: V]) -> String { "[" + d.keys.sorted().map { "\($0): \(d[$0]!)" }.joined(separator: ", ") + "]" }
func sorted<V>(_ d: [Int: V]) -> String { "[" + d.keys.sorted().map { "\($0): \(d[$0]!)" }.joined(separator: ", ") + "]" }

do {
    print("flip: \(try Kinds.flip(b: true))")
    print("echo_opt: \(show(try Kinds.echoOpt(s: "x"))) \(show(try Kinds.echoOpt(s: ""))) \(show(try Kinds.echoOpt(s: nil)))")
    print("count_opt: \(try Kinds.countOpt(a: [1, 2])) \(try Kinds.countOpt(a: [])) \(try Kinds.countOpt(a: nil))")
    print("upcase_all: \(try Kinds.upcaseAll(a: ["ab", "", "ß"]))")
    print("doubles: \(try Kinds.doubles(a: [1.5, -2.0]))")
    print("hsum: \(try Kinds.hsum(h: ["a": 2, "b": 5]))")
    print("swap: \(sorted(try Kinds.swap(h: ["k1": "v1", "k2": "v2"])))")
    print("squares: \(sorted(try Kinds.squares(h: [1: 3, 2: -4])))")
    print("tag: \(sorted(try Kinds.tag(h: [1: "a", 2: "b"])))")
    print("hsum_opt: \(try Kinds.hsumOpt(h: ["a": 1, "b": 2])) \(try Kinds.hsumOpt(h: nil))")
    print("count_strs: \(try Kinds.countStrs(a: ["a", "b", "c"])) \(try Kinds.countStrs(a: nil))")
    print("or_zero: \(try Kinds.orZero(x: 2.5)) \(try Kinds.orZero(x: nil))")
    print("bumped(before): \(String(describing: try Kinds.bumped()))")
    try Kinds.bump()
    try Kinds.bump()
    print("bumped(after): \(String(describing: try Kinds.bumped()))")
    print("split_opt: \(String(describing: try Kinds.splitOpt(s: "a,b"))) \(String(describing: try Kinds.splitOpt(s: "")))")
    print("counts_opt: \(String(describing: try Kinds.countsOpt(n: 3))) \(String(describing: try Kinds.countsOpt(n: -1)))")
    do {
        let s = try Kinds.binary()
        print("binary: unexpected ok \(s)")
    } catch let e as SpinelError {
        print("binary: \(e.className)")
    }
    print("nil_elem: \(try Kinds.nilElem())")
    do {
        let h = try Kinds.badKey()
        print("bad_key: unexpected ok \(h)")
    } catch let e as SpinelError {
        print("bad_key: \(e.className)")
    }
    // Works even when parameter names clash with generated-code internals
    print("shadow: \(try Kinds.shadow(out: 7, err: "ab", rc: ["x", "y", "z"]))")
    // Strings containing NUL round-trip unchanged
    print("nul: \(try Kinds.echoOpt(s: "a\u{0}b")!.utf8.count)")
} catch {
    print("unexpected error: \(error)")
}
