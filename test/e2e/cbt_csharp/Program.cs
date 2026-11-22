// スレッドを使うコアで、保存して後で呼ぶ Proc を C# のデリゲートで通す e2e テスト（test/e2e/cbt_core）。
// - ホストの呼び出しの中で呼ばれたデリゲートは、呼び出したスレッドで動く
// - コアの Thread から呼ばれたデリゲートは、その Thread（.NET のどのスレッドでもない）で動き、中からコアを呼べる
using CbtCore;

int mainId = Environment.CurrentManagedThreadId;
long[] onMain = new long[2], offMain = new long[2], sums = new long[2];
for (int k = 0; k < 2; k++)
{
    int j = k;
    long n = Cbt.On(x =>
    {
        if (Environment.CurrentManagedThreadId == mainId) Interlocked.Increment(ref onMain[j]);
        else Interlocked.Increment(ref offMain[j]);
        // 中からコアを呼ぶ（コアの Thread の上からでも、ふつうの呼び出しになる）
        Interlocked.Add(ref sums[j], Cbt.Add(x, 100));
    });
    if (k == 1) Console.WriteLine($"handlers {n}");
}
string Show(int j) => $"main {Interlocked.Read(ref onMain[j])} other {Interlocked.Read(ref offMain[j])}";

Cbt.Emit(1);
Console.WriteLine($"emit: a {Show(0)}, b {Show(1)}");

for (int i = 0; i < 5; i++) Cbt.EmitAsync(10);
long done = 0;
for (int i = 0; i < 20000 && done < 5; i++)
{
    done = Cbt.Finished();
    if (done < 5) Thread.Sleep(1);
}
Console.WriteLine($"emit_async: finished {done}, a {Show(0)}, b {Show(1)}");
Console.WriteLine($"sums {Interlocked.Read(ref sums[0])} {Interlocked.Read(ref sums[1])}");
Console.WriteLine($"cleared {Cbt.Clear()}");
