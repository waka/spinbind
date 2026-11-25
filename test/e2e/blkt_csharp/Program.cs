// e2e test for blocks in a threaded core as C# delegates (test/e2e/blkt_core).
// - Delegates run on the calling thread
// - A delegate can call the core, and can pass another delegate (nesting)
// - Several threads can pass delegates at the same time
using BlktCore;

static (long r, bool wrong, long inner) Run(long b, bool nest)
{
    int me = Environment.CurrentManagedThreadId;
    bool wrong = false;
    long inner = 0;
    long r = Blkt.EachN(4, i =>
    {
        if (Environment.CurrentManagedThreadId != me) wrong = true;
        if (nest)
        {
            Blkt.EachN(3, j =>
            {
                if (Environment.CurrentManagedThreadId != me) wrong = true;
                inner += j;
                return j;
            });
        }
        return Blkt.Add(b, i);
    });
    return (r, wrong, inner);
}

var (r, wrong, inner) = Run(100, true);
Console.WriteLine($"each_n: {r}, inner {inner}, block ran on the calling thread: {(wrong ? "no" : "yes")}");
var ok = new bool[4];
var ts = new Thread[4];
for (int t = 0; t < 4; t++)
{
    int tt = t;
    ts[t] = new Thread(() =>
    {
        ok[tt] = true;
        for (int k = 0; k < 200; k++)
        {
            var (r2, w2, in2) = Run(tt * 1000, k % 2 == 1);
            if (r2 != tt * 1000 * 4 + 6 || w2 || in2 != (k % 2) * 12) ok[tt] = false;
        }
    });
    ts[t].Start();
}
foreach (var th in ts) th.Join();
Console.WriteLine($"hosts: {(ok.All(x => x) ? "ok" : "NG")}");
