// e2e test covering every combination of types from C#
using System.Globalization;
using KindsCore;

CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;

static string Show(object? v) => v switch
{
    null => "null",
    string s => "\"" + s + "\"",
    System.Collections.IDictionary d => "{" + string.Join(", ", d.Keys.Cast<object>().Select(k => k.ToString()).OrderBy(k => k).Select(k => k + "=" + d[d.Keys.Cast<object>().First(x => x.ToString() == k)])) + "}",
    System.Collections.IEnumerable e => "[" + string.Join(", ", e.Cast<object>().Select(Show)) + "]",
    _ => v.ToString()!,
};

Console.WriteLine($"flip: {Kinds.Flip(true)}");
Console.WriteLine($"echo_opt: {Show(Kinds.EchoOpt("x"))} {Show(Kinds.EchoOpt(""))} {Show(Kinds.EchoOpt(null))}");
Console.WriteLine($"count_opt: {Kinds.CountOpt(new long[] { 1, 2 })} {Kinds.CountOpt(Array.Empty<long>())} {Kinds.CountOpt(null)}");
Console.WriteLine($"upcase_all: {Show(Kinds.UpcaseAll(new[] { "ab", "", "ß" }))}");
Console.WriteLine($"doubles: {Show(Kinds.Doubles(new[] { 1.5, -2.0 }))}");
Console.WriteLine($"hsum(Dictionary): {Kinds.Hsum(new Dictionary<string, long> { ["a"] = 2, ["b"] = 5 })}");
Console.WriteLine($"hsum(pairs): {Kinds.Hsum(new[] { KeyValuePair.Create("x", 1L), KeyValuePair.Create("y", 10L) })}");
Console.WriteLine($"swap: {Show(Kinds.Swap(new Dictionary<string, string> { ["k1"] = "v1", ["k2"] = "v2" }))}");
Console.WriteLine($"squares: {Show(Kinds.Squares(new Dictionary<long, long> { [1] = 3, [2] = -4 }))}");
Console.WriteLine($"tag: {Show(Kinds.Tag(new Dictionary<long, string> { [1] = "a", [2] = "b" }))}");
Console.WriteLine($"hsum_opt: {Kinds.HsumOpt(new Dictionary<string, long> { ["a"] = 1, ["b"] = 2 })} {Kinds.HsumOpt(null)}");
Console.WriteLine($"count_strs: {Kinds.CountStrs(new[] { "a", "b", "c" })} {Kinds.CountStrs(new List<string> { "x", "y" })} {Kinds.CountStrs(null)}");
Console.WriteLine($"or_zero: {Kinds.OrZero(2.5)} {Kinds.OrZero(null)}");
Console.WriteLine($"bumped(before): {Show(Kinds.Bumped())}");
Kinds.Bump();
Kinds.Bump();
Console.WriteLine($"bumped(after): {Show(Kinds.Bumped())}");
Console.WriteLine($"split_opt: {Show(Kinds.SplitOpt("a,b"))} {Show(Kinds.SplitOpt(""))}");
Console.WriteLine($"counts_opt: {Show(Kinds.CountsOpt(3))} {Show(Kinds.CountsOpt(-1))}");
try
{
    Kinds.Binary();
    Console.WriteLine("binary: unexpected ok");
}
catch (SpinelException e)
{
    Console.WriteLine($"binary: {e.ClassName}");
}
try
{
    Kinds.BadKey();
    Console.WriteLine("bad_key: unexpected ok");
}
catch (SpinelException e)
{
    Console.WriteLine($"bad_key: {e.ClassName}");
}
// Invalid UTF-16 (unpaired surrogates) throws instead of being silently replaced
try
{
    Kinds.Shadow(1, "\uD800", Array.Empty<string>());
    Console.WriteLine("lone surrogate: unexpected ok");
}
catch (ArgumentException e)
{
    Console.WriteLine($"lone surrogate: {e.GetType().Name}");
}
Console.WriteLine($"shadow: {Kinds.Shadow(7, "ab", new[] { "x", "y", "z" })}");
Console.WriteLine($"nil_elem: {Show(Kinds.NilElem())}");
try
{
    Kinds.UpcaseAll(null!);
}
catch (ArgumentNullException)
{
    Console.WriteLine("null arg: ArgumentNullException");
}
