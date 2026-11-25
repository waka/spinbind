// e2e test calling the threaded core (test/e2e/thr_core) from C#.
// - Callable from several threads (Parallel.For) at once
// - Calls keep going while a background Thread allocates heavily and triggers GC
// - Threads keep running after the call returns (including the one started in init)
// - Handles never disposed are released from the finalizer thread
using System.Diagnostics;
using ThrCore;

const int Hosts = 4;
const int Calls = 20_000;
const long ChurnN = 300_000;

using var tally = new Tally();

// Start a background Thread and return at once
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

// The Thread keeps running after the call returns and eventually finishes
var sw = Stopwatch.StartNew();
while (Thr.Churned() < ChurnN)
{
    if (sw.Elapsed > TimeSpan.FromSeconds(60)) throw new Exception("churn did not finish");
    Thread.Sleep(5);
}
Console.WriteLine($"churned {Thr.Churned()}");
Console.WriteLine($"tally {tally.Value()}");
Console.WriteLine($"gc ran: {(Thr.GcCount() > 0 ? "yes" : "no")}");

// The Thread started in init keeps running with no calls in flight
long t0 = Thr.Ticks();
Thread.Sleep(100);
long t1 = Thr.Ticks();
Console.WriteLine($"ticker advances: {(t1 > t0 ? "yes" : "no")}");

// Exceptions come back unchanged
try
{
    Thr.Fail("boom");
    Console.WriteLine("unexpected ok");
}
catch (SpinelException e)
{
    Console.WriteLine($"fail: {e.ClassName}: {e.RubyMessage}");
}

// Objects dropped without Dispose are released from the finalizer thread
for (int i = 0; i < 10_000; i++)
{
    _ = new Tally();
}
GC.Collect();
GC.WaitForPendingFinalizers();
Console.WriteLine($"after finalizers: {Thr.Add(1, 2)}");
