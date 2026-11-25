// e2e test for stored Procs as C# delegates (test/e2e/cb_core).
// - The core stores delegates and calls them from later calls
// - An exception from a delegate becomes a SpinelException of the call that invoked it
// - Reentrancy (calling the core from a delegate), passing strings and objects
// - When the core releases a delegate (GC), its reference is dropped (checked with WeakReference)
using System.Runtime.CompilerServices;
using CbCore;

static class Program
{
    static readonly List<(string Name, WeakReference Ref)> Tracked = new();

    // Track the delegate with a WeakReference (no strong reference may outlive this method)
    [MethodImpl(MethodImplOptions.NoInlining)]
    static T Track<T>(string name, T d) where T : Delegate
    {
        Tracked.Add((name, new WeakReference(d)));
        return d;
    }

    static void ShowCollected()
    {
        for (int i = 0; i < 3; i++)
        {
            GC.Collect();
            GC.WaitForPendingFinalizers();
        }
        var dead = Tracked.Where(t => !t.Ref.IsAlive).Select(t => t.Name).ToList();
        Console.WriteLine($"collected: {string.Join(",", dead)}");
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    static void Register(long[] sums)
    {
        Bus.On(Track("a", (Action<long>)(x =>
        {
            if (x == 99) throw new ArgumentException("rejected by the host");
            sums[0] += x;
            Console.WriteLine($"a got {x}");
        })));
        Console.WriteLine($"handlers {Bus.On(Track("b", (Action<long>)(x => { sums[1] += x; Console.WriteLine($"b got {x}"); })))}");
        Bus.SetFn(Track("fn", (Func<long, long>)(x => x + sums.Length - 1)));
        string tag = "reenter";
        Bus.On(Track("reenter", (Action<long>)(x => Console.WriteLine($"{tag} got {x}, apply gave {Bus.Apply(x)}"))));
        string l = "<", r = ">";
        Bus.SetFmt(Track("fmt", (Func<string, string>)(s => l + s + r)));
        char c = 'a';
        Bus.SetFilter(Track("filter", (Func<Item, bool>)(it => { using (it) return it.Name().StartsWith(c); })));
    }

    // Nullable delegate (null passes nil)
    [MethodImpl(MethodImplOptions.NoInlining)]
    static void SetHook()
    {
        string n = "hook";
        Bus.SetHook(Track("hook", (Action<string>)(s => Console.WriteLine($"{n} got {s}"))));
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    static Button MakeButton()
    {
        string n1 = "click1", n2 = "click2";
        var btn = new Button("ok", Track("click1", (Action<string, long>)((label, k) => Console.WriteLine($"{n1}: {label} clicked {k}"))));
        btn.Click();
        btn.OnClick(Track("click2", (Action<string, long>)((label, k) => Console.WriteLine($"{n2}: {label} clicked {k}"))));
        btn.Click();
        return btn;
    }

    static void Main()
    {
        var sums = new long[2];
        Register(sums);
        Bus.Emit(3);
        Console.WriteLine($"emit {Bus.Emit(4)}");
        Console.WriteLine($"sums {sums[0]} {sums[1]}");

        // A delegate's exception becomes SpinelException (RuntimeError, with the original type and message)
        try { Bus.Emit(99); }
        catch (SpinelException e) { Console.WriteLine($"raised {e.ClassName}: {e.RubyMessage}"); }

        Console.WriteLine($"apply {Bus.Apply(4)}");
        Bus.Emit(5);
        Console.WriteLine($"format {Bus.Format("hi")}");
        Console.WriteLine($"count {Bus.Count(new[] { "apple", "bob", "avocado" })}");

        SetHook();
        Console.WriteLine($"fired {Bus.FireHook("x")}");
        Bus.SetHook(null);
        Console.WriteLine($"fired {Bus.FireHook("y")}");

        // Method returning a Proc: invoke with Invoke, release with Dispose
        using (var add5 = Maker.Adder(5)) Console.WriteLine($"adder {add5.Invoke(10)}");
        var apple = new Item("apple");
        using (var lab = Maker.Labeler("item:")) Console.WriteLine($"labeler {lab.Invoke(apple, 3)}");
        using (var cnt = Maker.Counter())
        {
            cnt.Invoke("abc");
            cnt.Invoke("de");
        }
        Console.WriteLine($"counter {Maker.Calls()}");
        using (var may = Maker.Maybe(true))
        {
            var none = Maker.Maybe(false);
            Console.WriteLine($"maybe {may!.Invoke(4)}, none is {(none is null ? "nil" : "not nil")}");
        }
        // Proc returned by an instance method (captures self); still callable after the Item is disposed
        var greet = apple.Greeter();
        apple.Dispose();
        Console.WriteLine($"greeter {greet.Invoke("hello")}");
        greet.Dispose();
        // Calling after Dispose throws ObjectDisposedException
        try { greet.Invoke("again"); }
        catch (ObjectDisposedException e) { Console.WriteLine($"disposed {e.ObjectName}"); }
        // The host's delegate comes back as is
        Maker.Keep(x => x + 1);
        using (var kept = Maker.Kept()) Console.WriteLine($"kept {kept.Invoke(41)}");

        var btn = MakeButton();
        ShowCollected();

        // The reference is dropped when the core releases it (click2, held by Button, stays)
        Console.WriteLine($"cleared {Bus.Clear()}");
        ShowCollected();
        btn.Dispose();
        Bus.Clear();
        ShowCollected();
    }
}
