// 継承とポリモーフィズムを C# から通す e2e テスト（test/e2e/inh_core）
// - 子クラスは C# の継承で親のメソッドが使え、親の型の引数に渡せる
// - 親の型で返ったものも、実際のクラスのオブジェクトになっている（is / as で判定できる）
using InhCore;

using var dog = new Dog("rex");
using var cat = Zoo.Cat("tama");
using var pup = new Puppy("chibi");

Console.WriteLine($"dog: {dog.Name()} {dog.Speak()} {dog.Fetch()}");
Console.WriteLine($"puppy: {pup.Name()} {pup.Speak()} {pup.Fetch()}");
Console.WriteLine($"cat: {cat.Name()} {cat.Speak()}");
Console.WriteLine($"hear: {Zoo.Hear(dog)} / {Zoo.Hear(cat)} / {Zoo.Hear(pup)}");
Console.WriteLine($"walk(puppy): {Zoo.Walk(pup)}");

// 親の型の戻り値は、実際のクラスのオブジェクトとして返る
using var a0 = Zoo.Any(0);
using var a1 = Zoo.Any(1);
Console.WriteLine($"any: {a0.GetType().Name} {a1.GetType().Name}");
if (a0 is Dog d0) Console.WriteLine($"is Dog: {d0.Fetch()}");
Console.WriteLine($"a1 as Dog: {(a1 as Dog) is null}");

// 親の型の配列のように扱う
Animal[] all = { dog, cat, pup };
Console.WriteLine($"speaks: {string.Join(",", all.Select(a => a.Speak()))}");
Console.WriteLine($"same object: {all[2].SameObject(pup)}");

// 親の型の配列: 要素も実際のクラスのオブジェクトとして返る
var zall = Zoo.All();
Console.WriteLine($"all: {string.Join(",", zall.Select(a => a.GetType().Name))}");
Console.WriteLine($"chorus: {Zoo.Chorus(zall)} / {Zoo.Chorus(new Animal[] { dog, cat, pup })}");
var dogs = Zoo.Dogs();
Console.WriteLine($"dogs: {string.Join(",", dogs.Select(d => d.GetType().Name))} / walk_all: {Zoo.WalkAll(dogs)}");
try
{
    Zoo.WalkAll(new Dog[] { dog, (Dog)zall[0] });
    Console.WriteLine("walk_all ok");
}
catch (SpinelException e)
{
    Console.WriteLine($"unexpected: {e.ClassName}");
}
Console.WriteLine($"cats: {string.Join(",", Zoo.Cats().Select(c => c.Name()))}");
foreach (var a in zall) a.Dispose();
foreach (var d in dogs) d.Dispose();

// クラスメソッド（静的メソッド）。子クラスから呼ぶと子クラスのインスタンスができる
using (var c1 = Dog.Create("made"))
using (var c2 = Puppy.Create("pp"))
{
    Console.WriteLine($"create: {c1.GetType().Name} {c2.GetType().Name}");
}
Console.WriteLine($"Cat.Add: {Cat.Add(2, 3)} / Dog.Kind: {Dog.Kind()} / Puppy.Kind: {Puppy.Kind()}");

// Integer キーで、値に子クラスが混ざる Hash（値は実際のクラスのオブジェクト）
var num = Zoo.Numbered();
Console.WriteLine($"numbered: {num[1].GetType().Name} {num[2].GetType().Name} / num_voices: {Zoo.NumVoices(num)}");
Console.WriteLine($"num_voices(mixed): {Zoo.NumVoices(new Dictionary<long, Animal> { [7] = pup, [8] = cat })}");
foreach (var v in num.Values) v.Dispose();

// nil 許容の親の型の配列
Console.WriteLine($"opt_chorus: {Zoo.OptChorus(null)} / {Zoo.OptChorus(new Animal[] { dog, pup })}");
var ma = Zoo.MaybeAll(0)!;
Console.WriteLine($"maybe_all: {Zoo.MaybeAll(-1) is null} {string.Join(",", ma.Select(a => a.GetType().Name))}");
foreach (var a in ma) a.Dispose();

// 親の型を値にする Hash
Console.WriteLine($"voices: {Zoo.Voices(new Dictionary<string, Animal> { ["a"] = dog, ["b"] = cat })}");
var pets = Zoo.Pets();
foreach (var k in pets.Keys.OrderBy(k => k))
{
    Console.WriteLine($"pet {k}: {pets[k].Speak()} {pets[k].GetType().Name}");
}
foreach (var v in pets.Values) v.Dispose();
