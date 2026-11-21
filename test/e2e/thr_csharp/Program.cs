// スレッドを使うコア（test/e2e/thr_core）を C# から呼ぶ e2e テスト。
// - 複数のスレッド（Parallel.For）から同時に呼べる
// - 裏の Thread が割り当てを繰り返して GC を起こしている間も、呼び出しが止まらない
// - 呼び出しから戻った後も Thread が動き続ける（init で起こした Thread も）
// - Dispose しなかったハンドルは、ファイナライザのスレッドから解放される
using System.Diagnostics;
using ThrCore;

const int Hosts = 4;
const int Calls = 20_000;
const long ChurnN = 300_000;

using var tally = new Tally();

// 裏の Thread を起こしてすぐ戻る
Console.WriteLine($"churn returned {Thr.Churn(ChurnN, tally)}");

Parallel.For(0, Hosts, new ParallelOptions { MaxDegreeOfParallelism = Hosts }, t =>
{
    long id = t * 1_000_000L;
    for (long i = 0; i < Calls; i++)
    {
        long r = Thr.Add(i, id);
        if (r != i + id) throw new Exception($"Add({i}, {id}) = {r}");
        if (i % 100 == 0) tally.Bump(1);
    }
});
Console.WriteLine($"hosts: {Hosts} threads x {Calls} calls ok");

// 呼び出しから戻った後も Thread が動き続け、いずれ終わる
var sw = Stopwatch.StartNew();
while (Thr.Churned() < ChurnN)
{
    if (sw.Elapsed > TimeSpan.FromSeconds(60)) throw new Exception("churn did not finish");
    Thread.Sleep(5);
}
Console.WriteLine($"churned {Thr.Churned()}");
Console.WriteLine($"tally {tally.Value()}");
Console.WriteLine($"gc ran: {(Thr.GcCount() > 0 ? "yes" : "no")}");

// init で起こした Thread は、呼び出しが無い間も動いている
long t0 = Thr.Ticks();
Thread.Sleep(100);
long t1 = Thr.Ticks();
Console.WriteLine($"ticker advances: {(t1 > t0 ? "yes" : "no")}");

// 例外はそのまま返る
try
{
    Thr.Fail("boom");
    Console.WriteLine("unexpected ok");
}
catch (SpinelException e)
{
    Console.WriteLine($"fail: {e.ClassName}: {e.RubyMessage}");
}

// Dispose せずに捨てたものは、ファイナライザのスレッドから解放される
for (int i = 0; i < 10_000; i++)
{
    _ = new Tally();
}
GC.Collect();
GC.WaitForPendingFinalizers();
Console.WriteLine($"after finalizers: {Thr.Add(1, 2)}");
