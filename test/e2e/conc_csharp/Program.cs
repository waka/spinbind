// e2e test for concurrent (host calls run in parallel) from C# (test/e2e/conc_core).
// Timings vary by machine, so stdout gets only verdicts (actual times go to stderr)
using System.Diagnostics;
using ConcCore;

Console.WriteLine($"add: {Conc.Add(40, 2)}");

// Other calls finish during a slow call (and exceptions do not get mixed up)
var sw = Stopwatch.StartNew();
var slow = Task.Run(() => { Conc.Work(1500); return sw.Elapsed; });
Thread.Sleep(20);
var fast = Enumerable.Range(1, 3).Select(id => Task.Run(() =>
{
    int bad = 0;
    for (int i = 0; i < 100; i++)
    {
        if (Conc.Add(id, i) != id + i) bad++;
        long x = id * 1000 + i;
        try
        {
            if (Conc.Boom(x) != x || x % 2 == 1) bad++;
        }
        catch (SpinelException e)
        {
            if (!(x % 2 == 1 && e.ClassName == "ArgumentError" && e.RubyMessage == $"boom {x}")) bad++;
        }
    }
    return (sw.Elapsed, bad);
})).ToArray();
Task.WaitAll(fast);
var slowDone = slow.Result;
Console.Error.WriteLine($"slow {slowDone.TotalMilliseconds:F0} ms, fast {string.Join(", ", fast.Select(f => f.Result.Item1.TotalMilliseconds.ToString("F0")))} ms");
bool before = fast.All(f => f.Result.Item1 < slowDone);
Console.WriteLine($"fast calls finished during the slow one: {(before ? "yes" : "no")}, mismatches {fast.Sum(f => f.Result.bad)}");

// Concurrent slow calls overlap (serially they take at least 3.2 s, so less means overlap). Threads are created directly to avoid waiting for the thread pool to grow
sw.Restart();
var ts = Enumerable.Range(0, 16).Select(_ => new Thread(() => Conc.Work(200))).ToArray();
foreach (var t in ts) t.Start();
foreach (var t in ts) t.Join();
var el = sw.Elapsed;
Console.Error.WriteLine($"16 x work(200): {el.TotalMilliseconds:F0} ms");
Console.WriteLine($"16 slow calls overlapped: {(el.TotalMilliseconds < 3000 ? "yes" : "no")}");

// Blocks run on the calling thread and can call the core
int blkBad = 0;
var bts = Enumerable.Range(0, 4).Select(_ => new Thread(() =>
{
    int me = Environment.CurrentManagedThreadId;
    for (int k = 0; k < 20; k++)
    {
        int wrong = 0;
        long r = Conc.MapSum(10, i =>
        {
            if (Environment.CurrentManagedThreadId != me) wrong++;
            return Conc.Add(i * i, 0);
        });
        if (r != 285 || wrong != 0) Interlocked.Increment(ref blkBad);
    }
})).ToArray();
foreach (var t in bts) t.Start();
foreach (var t in bts) t.Join();
Console.WriteLine($"blocks on the calling threads with nested calls: {(blkBad == 0 ? "ok" : "NG")}");

// Shared object
using var counter = new Counter();
var cts = Enumerable.Range(0, 4).Select(_ => new Thread(() => { for (int i = 0; i < 1000; i++) counter.Add(1); })).ToArray();
foreach (var t in cts) t.Start();
foreach (var t in cts) t.Join();
Console.WriteLine($"shared counter: {counter.Value()}");

// Procs: called within a call, they run on the calling thread; from a core Thread, on some other thread
int mainId = Environment.CurrentManagedThreadId;
long onMain = 0, offMain = 0, sum = 0;
Conc.On(x =>
{
    long v = Conc.Add(x, 0);
    if (Environment.CurrentManagedThreadId == mainId) Interlocked.Increment(ref onMain);
    else Interlocked.Increment(ref offMain);
    Interlocked.Add(ref sum, v);
});
Conc.Emit(5);
Conc.EmitLater(30, 7);
for (int i = 0; i < 2000; i++)
{
    if (Conc.Fired() >= 1) break;
    Thread.Sleep(1);
}
Console.WriteLine($"procs: on the calling thread {Interlocked.Read(ref onMain)}, from a core thread {Interlocked.Read(ref offMain)}, sum {Interlocked.Read(ref sum)}");

// async: await two slow calls at once (serially at least 600 ms), object methods, exceptions
sw.Restart();
var ws = await Task.WhenAll(Conc.WorkAsync(300), Conc.WorkAsync(300));
var ael = sw.Elapsed;
Console.Error.WriteLine($"2 x WorkAsync(300): {ael.TotalMilliseconds:F0} ms");
using var c2 = new Counter();
long cv = await c2.AddAsync(5);
string cls = "none";
try { await Conc.BoomAsync(1); } catch (SpinelException e) { cls = e.ClassName; }
Console.WriteLine($"async: two slow calls overlapped {(ael.TotalMilliseconds < 590 && ws.All(w => w == 300) ? "yes" : "no")}, counter {cv}, error {cls}");
