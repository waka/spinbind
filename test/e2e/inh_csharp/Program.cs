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

// 親の型を値にする Hash
Console.WriteLine($"voices: {Zoo.Voices(new Dictionary<string, Animal> { ["a"] = dog, ["b"] = cat })}");
var pets = Zoo.Pets();
foreach (var k in pets.Keys.OrderBy(k => k))
{
    Console.WriteLine($"pet {k}: {pets[k].Speak()} {pets[k].GetType().Name}");
}
foreach (var v in pets.Values) v.Dispose();
