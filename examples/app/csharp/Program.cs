// Example app for the spinbind-generated C# bindings
using System.Globalization;
using HogeCore;

CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;

Console.WriteLine($"add: {Hoge.Add(40, 2)}");
Console.WriteLine($"greet: {Hoge.Greet("C#")}");
Console.WriteLine($"find_index(9): {Hoge.FindIndex(new long[] { 5, 7, 9 }, 9)}");
Console.WriteLine($"find_index(4): {(Hoge.FindIndex(new long[] { 5, 7, 9 }, 4) is null ? "null" : "value")}");
Console.WriteLine($"half(7): {Hoge.Half(7)}");
Console.WriteLine($"half(null): {(Hoge.Half(null) is null ? "null" : "value")}");
Console.WriteLine($"positive?(-3): {Hoge.IsPositive(-3)}");

// Both string[] and List<string> are accepted
Console.WriteLine($"lengths: {string.Join(" ", Hoge.Lengths(new[] { "a", "bcd", "" }))}");
Console.WriteLine($"lengths(list): {string.Join(" ", Hoge.Lengths(new List<string> { "日本語", "xy" }))}");

Console.WriteLine($"sum: {Hoge.Sum(new[] { 0.5, 1.25, 2.0 })}");
Console.WriteLine($"sum(empty): {Hoge.Sum(Array.Empty<double>())}");

var counts = Hoge.WordCount("b a b c b");
Console.WriteLine("word_count: " + string.Join(" ", counts.OrderBy(kv => kv.Key).Select(kv => $"{kv.Key}={kv.Value}")));

try
{
    Hoge.Check(0);
}
catch (SpinelException e)
{
    Console.WriteLine($"check(0) raised {e.ClassName}: {e.RubyMessage}");
}
Console.WriteLine($"check(5): {Hoge.Check(5)}");

// Todo list: classes and objects, blocks, stored Procs, exceptions
using (var list = new TodoList("home"))
{
    // Stored Proc (a delegate), called on every add and complete
    list.OnChange((ev, item) => Console.WriteLine($"change: {ev} {item.Title()}"));
    var milk = list.Add("milk");
    list.Add("bread");
    list.Add("eggs");
    list.Complete(milk.Id());
    // Block (a delegate used only during the call)
    var n = list.EachPending(item => Console.WriteLine($"pending: #{item.Id()} {item.Title()}"));
    Console.WriteLine($"pending count: {n}");
    // Same Ruby object, so milk sees the result of Complete
    Console.WriteLine($"milk done?: {(milk.IsDone() ? "true" : "false")}");
    try
    {
        list.Complete(99);
    }
    catch (SpinelException e)
    {
        Console.WriteLine($"complete(99) raised {e.ClassName}: {e.RubyMessage}");
    }
    Console.WriteLine($"tasks: {string.Join(", ", list.Tasks().Select(t => t.Title()))}");
}

// Calls from several threads (serialized inside the library)
Parallel.For(0, 4, t =>
{
    for (int i = 0; i < 2000; i++)
    {
        var name = $"w{t}-{i}";
        var got = Hoge.Greet(name);
        if (got != $"Hello, {name}!") throw new Exception("mismatch: " + got);
    }
});
Console.WriteLine("threads: ok");
