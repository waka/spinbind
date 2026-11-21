// ブロック（呼び出しの中で使い切るもの）を C# のデリゲートで通す e2e テスト（test/e2e/blk_core）。
// - 値の受け渡しとデリゲートの戻り値（Action / Func）。ラムダは外の変数を書き換えてよい
// - デリゲートが投げた例外は Ruby の例外になり、呼び出しが失敗したら元の例外が投げ直される
// - 再入（デリゲートの中からコアを呼ぶ。ブロックの入れ子も）と、ブロックの外へ持ち出したオブジェクト
using BlkCore;

long sum = 0, calls = 0;
long r = Blk.EachN(4, i => { sum += i; calls++; });
Console.WriteLine($"each_n: ret={r} sum={sum} calls={calls}");
Console.WriteLine($"map_sum: {Blk.MapSum(4, i => i * i)}");
Console.WriteLine($"pick: {string.Join(",", Blk.Pick(new[] { "a", "bb", "ccc" }, s => s.Length > 1))}");
Console.WriteLine($"render: {Blk.Render(3, (i, f) => $"{i}:{f:0.0}")}");
Console.WriteLine($"scale: {Blk.Scale(1.5, x => x + 1.0):0.0}");

// デリゲートが投げた例外: 元の例外がそのまま投げ直される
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

// オブジェクト・再入・入れ子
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

// 中の呼び出しの SpinelException が、外の呼び出しから同じ型で出てくる
try
{
    Blk.EachN(1, _ => Blk.EachN(1, _ => throw new SpinelException("KeyError", "inner")));
}
catch (SpinelException e)
{
    Console.WriteLine($"nested error: {e.ClassName}: {e.RubyMessage}");
}
// Ruby 側で raise された例外（ブロックの外）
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
