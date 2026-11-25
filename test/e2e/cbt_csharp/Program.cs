// e2e test for stored Procs in a threaded core as C# delegates (test/e2e/cbt_core).
// - Called within a host call, a delegate runs on the calling thread
// - Called from a core Thread, it runs on that Thread (not a .NET thread) and can call the core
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
        // Calling the core from here is an ordinary call, even on a core Thread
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
