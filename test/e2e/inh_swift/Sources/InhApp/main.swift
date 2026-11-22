// 継承とポリモーフィズムを Swift から通す e2e テスト（test/e2e/inh_core）
// - Ruby の継承は Swift のクラスの継承。Dog は Animal の引数に渡せる
// - 親の型で返ったものも、実際のクラスのオブジェクトなので as? / is で子として扱える
import InhCore

do {
    let dog = try Dog(name: "rex")
    let cat = try Zoo.cat(n: "tama")
    let pup = try Puppy(name: "chibi")

    // 親のメソッドを子で呼ぶ（Animal#speak は Ruby 側で子の実装に振り分けられる）
    print("dog: \(try dog.name()) \(try dog.speak()) \(try dog.fetch())")
    print("puppy: \(try pup.name()) \(try pup.speak()) \(try pup.fetch())")
    print("cat: \(try cat.name()) \(try cat.speak())")
    print("hear: \(try Zoo.hear(a: dog)) / \(try Zoo.hear(a: cat)) / \(try Zoo.hear(a: pup))")
    print("walk(puppy): \(try Zoo.walk(d: pup))")

    // 親の型で返ったものを as? / is で調べる
    let a0 = try Zoo.any(i: 0)
    let a1 = try Zoo.any(i: 1)
    print("is: a0 is Dog=\(a0 is Dog) a1 is Dog=\(a1 is Dog) a1 is Cat=\(a1 is Cat)")
    print("downcast: \(try (a0 as! Dog).fetch())")
    if let _ = a1 as? Dog { print("unexpected Dog") } else { print("not a Dog: \(try a1.name())") }

    // アップキャストと同一性
    let asAnimal: Animal = pup
    print("upcast same object: \(asAnimal.sameObject(pup))")
    print("round trip: \(try (asAnimal as! Puppy).speak())")

    print("voices: \(try Zoo.voices(h: ["a": dog, "b": cat]))")
    let all = try Zoo.all()
    print("all: \(try all.map { "\(try $0.name()):\($0 is Dog)" })")
    print("chorus: \(try Zoo.chorus(xs: all))")
    print("chorus(mixed): \(try Zoo.chorus(xs: [dog, cat, pup]))")
    let dogs = try Zoo.dogs()
    print("dogs: \(dogs.count) / walk_all: \(try Zoo.walkAll(xs: dogs))")
    print("walk_all(dogs): \(try Zoo.walkAll(xs: [dog, try Dog(name: "x")]))")
    print("cats: \(try Zoo.cats().map { try $0.name() }.joined(separator: ","))")
    // クラスメソッド。継承したものも子クラスから呼べ、子から呼ぶと Ruby 側も子から呼ぶ
    print("Dog.create is Dog: \(try Dog.create(name: "made") is Dog), Puppy.create is Puppy: \(try Puppy.create(name: "pp") is Puppy)")
    print("Cat.add: \(try Cat.add(a: 2, b: 3)) / Dog.kind: \(try Dog.kind()) / Puppy.kind: \(try Puppy.kind())")
    let num = try Zoo.numbered()
    print("numbered: 1 is Dog \(num[1]! is Dog), 2 is Cat \(num[2]! is Cat) / num_voices: \(try Zoo.numVoices(h: num))")
    print("num_voices(mixed): \(try Zoo.numVoices(h: [7: pup, 8: cat]))")
    print("opt_chorus: \(try Zoo.optChorus(xs: nil)) / \(try Zoo.optChorus(xs: [dog, pup]))")
    let ma = try Zoo.maybeAll(n: 0)!
    print("maybe_all: \(try Zoo.maybeAll(n: -1) == nil) \(ma.count) / first is Dog: \(ma[0] is Dog)")
    let pets = try Zoo.pets()
    for k in pets.keys.sorted() {
        let p = pets[k]!
        print("pet \(k): \(try p.speak()) dog=\(p is Dog)")
    }
} catch {
    print("unexpected error: \(error)")
}
