// e2e test for blocks (used up within the call) as C# delegates (test/e2e/blk_core).
// - Passing values and delegate results (Action / Func); lambdas may mutate outer variables
// - An exception from a delegate becomes a Ruby exception; the original is rethrown when the call fails
// - Reentrancy (calling the core from a delegate, nested blocks) and objects kept after the block
using BlkCore;

long sum = 0, calls = 0;
long r = Blk.EachN(4, i => { sum += i; calls++; });
Console.WriteLine($"each_n: ret={r} sum={sum} calls={calls}");
Console.WriteLine($"map_sum: {Blk.MapSum(4, i => i * i)}");
Console.WriteLine($"pick: {string.Join(",", Blk.Pick(new[] { "a", "bb", "ccc" }, s => s.Length > 1))}");
Console.WriteLine($"render: {Blk.Render(3, (i, f) => $"{i}:{f:0.0}")}");
Console.WriteLine($"scale: {Blk.Scale(1.5, x => x + 1.0):0.0}");

// An exception from a delegate is rethrown as is
calls = 0;
try
{
    Blk.EachN(5, i =>
    {
        if (i == 2) throw new ArgumentException("stopped by the host");
        calls++;
    });
}
catch (ArgumentException e)
{
    Console.WriteLine($"error: {e.GetType().Name}: {e.Message}, calls={calls}");
}

// Objects, reentrancy, nesting
using var bag = Bag.Build(3, i => $"item{i}");
var names = new List<string>();
long hits = 0, inner = 0;
Item? kept = null;
r = bag.EachItem(item =>
{
    names.Add(item.Name());
    hits += item.Hit();
    Blk.EachN(3, i => { inner += i; });
    kept?.Dispose();
    kept = item;
});
Console.WriteLine($"each_item: ret={r} names={string.Join(",", names)} hits={hits} inner={inner}");
Console.WriteLine($"kept: {kept!.Name()} hit={kept.Hit()}");
kept.Dispose();
Console.WriteLine($"count_if: {bag.CountIf(2, (name, k) => name.Length + k > 6)}");

// An inner call's SpinelException comes out of the outer call with the same type
try
{
    Blk.EachN(1, _ => Blk.EachN(1, _ => throw new SpinelException("KeyError", "inner")));
}
catch (SpinelException e)
{
    Console.WriteLine($"nested error: {e.ClassName}: {e.RubyMessage}");
}
// Exception raised on the Ruby side (outside the block)
try
{
    Blk.Render(1, (i, f) => null!);
}
catch (InvalidOperationException e)
{
    Console.WriteLine($"null string: {e.Message}");
}
Console.WriteLine($"after errors: {Blk.MapSum(3, i => i)}");
Console.WriteLine($"plain: {Blk.Plain(41)}");
