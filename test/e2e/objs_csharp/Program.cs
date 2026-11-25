// e2e test for passing objects from C#
using ObjsCore;

using var apple = new Item("apple", 120);
using var pear = new Item("pear", 90);
Console.WriteLine($"name/price: {apple.Name()} {apple.Price()}");
Console.WriteLine($"total: {Shop.Total(apple, pear)} {Shop.Total(apple, null)}");

// SameObject is true when the same Ruby object comes back
using (var cheap = Shop.Cheapest(apple, pear))
{
    Console.WriteLine($"cheapest is pear: {cheap.SameObject(pear)}");
}

apple.Discount(50);
Console.WriteLine($"label: {Shop.Label(apple)}");
Console.WriteLine($"label(null): {Shop.Label(null)}");

using var list = new TodoList(3);
Console.WriteLine($"empty? {list.IsEmpty()}");
list.Add("milk");
list.Add("bread");
using var other = new TodoList(5);
other.Add("butter");
using var merged = list.Merge(other);
Console.WriteLine($"merged: {string.Join(",", merged.Items())} cap={merged.Cap()}");
Console.WriteLine($"find: {merged.Find("br") ?? "null"} {merged.Find("zz") ?? "null"}");

list.Add("eggs");
try
{
    list.Add("jam");
    Console.WriteLine("unexpected ok");
}
catch (SpinelException e)
{
    Console.WriteLine($"full: {e.ClassName}: {e.RubyMessage}");
}

// Disposed references cannot be used
var gone = new Item("gone", 1);
gone.Dispose();
try
{
    gone.Name();
}
catch (ObjectDisposedException)
{
    Console.WriteLine("disposed: ObjectDisposedException");
}

// Objects dropped without Dispose are freed by the finalizer; held references survive
for (int i = 0; i < 100_000; i++)
{
    _ = new Item($"tmp-{i}", i);
}
GC.Collect();
GC.WaitForPendingFinalizers();
for (int i = 0; i < 100_000; i++)
{
    using var tmp = new Item($"tmp2-{i}", i);
}
Console.WriteLine($"pear still alive: {pear.Name()}");

// Used from several threads
using var shared = new TodoList(10_000);
Parallel.For(0, 4, t =>
{
    for (int i = 0; i < 1000; i++) shared.Add($"t{t}-{i}");
});
Console.WriteLine($"threads: {shared.Items().Length}");

// Object arrays: received as Item[], passed as IReadOnlyList<Item>
var bundle = Shop.Bundle(3);
Console.WriteLine($"bundle: {bundle.Length} items, sum {Shop.Sum(bundle)}");
var cheapArr = Shop.Cheaper(new List<Item> { bundle[0], bundle[2], apple }, 25);
Console.WriteLine($"cheaper: {cheapArr.Length} items, first is bundle[0]: {cheapArr[0].SameObject(bundle[0])}");
// Disposed elements cannot be passed
bundle[1].Dispose();
try
{
    Shop.Sum(bundle);
    Console.WriteLine("disposed element: unexpected ok");
}
catch (ObjectDisposedException)
{
    Console.WriteLine("disposed element: ObjectDisposedException");
}
foreach (var b in bundle) b.Dispose();
foreach (var c in cheapArr) c.Dispose();

// Arrays via instance methods and constructor; disposed Items survive because Basket holds them
var x = new Item("x", 5);
var y = new Item("y", 50);
using var basket = new Basket(new[] { x, y });
x.Dispose();
y.Dispose();
for (int i = 0; i < 100_000; i++)
{
    using var t = new Item($"t-{i}", i);
}
GC.Collect();
GC.WaitForPendingFinalizers();
long bn;
using (var z = new Item("z", 7)) bn = basket.AddAll(new[] { z });
var bc = basket.CheaperThan(10);
Console.WriteLine($"basket: {bn} items, cheaper_than(10): {string.Join(",", bc.Select(i => i.Name()))}, items: {basket.Items().Length}");
foreach (var c in bc) c.Dispose();

// Hash with object values: received as Dictionary<string, Item>, passed as IEnumerable<KeyValuePair<string, Item>>
var cat = Shop.Catalog(2);
Console.WriteLine($"catalog: {cat.Count} entries ({string.Join(",", cat.Keys.OrderBy(k => k))}), hprice {Shop.Hprice(cat)}");
using (var picked = Shop.Pick(cat, "k1"))
{
    Console.WriteLine($"pick(k1) is the same object: {picked!.SameObject(cat["k1"])}");
}
Console.WriteLine($"pick(zz): {Shop.Pick(new Dictionary<string, Item> { ["a"] = apple }, "zz") is null}");
Console.WriteLine($"hcount: {Shop.Hcount(null)} {Shop.Hcount(new Dictionary<string, Item> { ["a"] = apple, ["b"] = pear })}");
foreach (var v in cat.Values) v.Dispose();

// Integer-keyed Hash with object values
var ids = Shop.IdMap(2);
Console.WriteLine($"id_map: {string.Join(",", ids.Keys.OrderBy(k => k))}, id_total {Shop.IdTotal(ids)}");
using (var ip = Shop.IdPick(ids, 20))
{
    Console.WriteLine($"id_pick(20) is the same object: {ip!.SameObject(ids[20])}");
}
Console.WriteLine($"id_count: {Shop.IdCount(null)} {Shop.IdCount(new Dictionary<long, Item> { [1] = apple, [2] = pear })}");
// Nullable object array
Console.WriteLine($"opt_sum: {Shop.OptSum(new[] { apple, pear })} {Shop.OptSum(null)}");
var mb = Shop.MaybeBundle(2);
Console.WriteLine($"maybe_bundle: {Shop.MaybeBundle(-1) is null} {mb?.Length}");
foreach (var b in mb!) b.Dispose();
try
{
    Shop.BigKey();
    Console.WriteLine("big_key: unexpected ok");
}
catch (SpinelException e)
{
    Console.WriteLine($"big_key: {e.ClassName}");
}
foreach (var v in ids.Values) v.Dispose();

// Class methods (static)
using var free = Item.Free("gift");
Console.WriteLine($"Item.Free: {free.Name()} {free.Price()}");
