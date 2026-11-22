// 保存して後で呼ぶ Proc を C# のデリゲートで通す e2e テスト（test/e2e/cb_core）。
// - デリゲートはコアが保存し、後の呼び出しの中から呼ばれる
// - デリゲートが投げた例外は、デリゲートを呼んだ呼び出しの SpinelException になる
// - 再入（デリゲートの中からコアを呼ぶ）、文字列・オブジェクトの受け渡し
// - コアが手放すと（GC で回収されると）デリゲートへの参照が外れる（WeakReference で確かめる）
using System.Runtime.CompilerServices;
using CbCore;

static class Program
{
    static readonly List<(string Name, WeakReference Ref)> Tracked = new();

    // デリゲートを WeakReference で追う（このメソッドの外に強い参照を残さない）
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

    // nil 許容のデリゲート（null を渡すと nil）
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

        // デリゲートが投げた例外は SpinelException（RuntimeError、元の例外の型とメッセージ）になる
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

        // Proc を返すメソッド: Invoke で呼び、Dispose で手放す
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
        // インスタンスメソッドが返す Proc（self を閉じ込める）。Item を Dispose した後も呼べる
        var greet = apple.Greeter();
        apple.Dispose();
        Console.WriteLine($"greeter {greet.Invoke("hello")}");
        greet.Dispose();
        // Dispose した後に呼ぶと ObjectDisposedException
        try { greet.Invoke("again"); }
        catch (ObjectDisposedException e) { Console.WriteLine($"disposed {e.ObjectName}"); }
        // ホストが渡したデリゲートがそのまま返ってくる
        Maker.Keep(x => x + 1);
        using (var kept = Maker.Kept()) Console.WriteLine($"kept {kept.Invoke(41)}");

        var btn = MakeButton();
        ShowCollected();

        // コアが手放すと参照が外れる（Button が持つ click2 は残る）
        Console.WriteLine($"cleared {Bus.Clear()}");
        ShowCollected();
        btn.Dispose();
        Bus.Clear();
        ShowCollected();
    }
}
