// e2e test for inheritance and polymorphism from C# (test/e2e/inh_core)
// - Subclasses get parent methods via C# inheritance and can be passed as the parent type
// - Values returned as the parent type are objects of their actual class (is / as work)
using InhCore;

using var dog = new Dog("rex");
using var cat = Zoo.Cat("tama");
using var pup = new Puppy("chibi");

Console.WriteLine($"dog: {dog.Name()} {dog.Speak()} {dog.Fetch()}");
Console.WriteLine($"puppy: {pup.Name()} {pup.Speak()} {pup.Fetch()}");
Console.WriteLine($"cat: {cat.Name()} {cat.Speak()}");
Console.WriteLine($"hear: {Zoo.Hear(dog)} / {Zoo.Hear(cat)} / {Zoo.Hear(pup)}");
Console.WriteLine($"walk(puppy): {Zoo.Walk(pup)}");

// Values returned as the parent type come back as their actual class
using var a0 = Zoo.Any(0);
using var a1 = Zoo.Any(1);
Console.WriteLine($"any: {a0.GetType().Name} {a1.GetType().Name}");
if (a0 is Dog d0) Console.WriteLine($"is Dog: {d0.Fetch()}");
Console.WriteLine($"a1 as Dog: {(a1 as Dog) is null}");

// Treat as an array of the parent type
Animal[] all = { dog, cat, pup };
Console.WriteLine($"speaks: {string.Join(",", all.Select(a => a.Speak()))}");
Console.WriteLine($"same object: {all[2].SameObject(pup)}");

// Parent-type arrays: elements also come back as their actual class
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

// Class methods (static): called on a subclass, they create a subclass instance
using (var c1 = Dog.Create("made"))
using (var c2 = Puppy.Create("pp"))
{
    Console.WriteLine($"create: {c1.GetType().Name} {c2.GetType().Name}");
}
Console.WriteLine($"Cat.Add: {Cat.Add(2, 3)} / Dog.Kind: {Dog.Kind()} / Puppy.Kind: {Puppy.Kind()}");

// Integer-keyed Hash whose values mix subclasses (values are of their actual class)
var num = Zoo.Numbered();
Console.WriteLine($"numbered: {num[1].GetType().Name} {num[2].GetType().Name} / num_voices: {Zoo.NumVoices(num)}");
Console.WriteLine($"num_voices(mixed): {Zoo.NumVoices(new Dictionary<long, Animal> { [7] = pup, [8] = cat })}");
foreach (var v in num.Values) v.Dispose();

// Nullable parent-type array
Console.WriteLine($"opt_chorus: {Zoo.OptChorus(null)} / {Zoo.OptChorus(new Animal[] { dog, pup })}");
var ma = Zoo.MaybeAll(0)!;
Console.WriteLine($"maybe_all: {Zoo.MaybeAll(-1) is null} {string.Join(",", ma.Select(a => a.GetType().Name))}");
foreach (var a in ma) a.Dispose();

// Hash with parent-type values
Console.WriteLine($"voices: {Zoo.Voices(new Dictionary<string, Animal> { ["a"] = dog, ["b"] = cat })}");
var pets = Zoo.Pets();
foreach (var k in pets.Keys.OrderBy(k => k))
{
    Console.WriteLine($"pet {k}: {pets[k].Speak()} {pets[k].GetType().Name}");
}
foreach (var v in pets.Values) v.Dispose();
