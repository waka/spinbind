# C# のプロジェクト（.csproj と .g.cs）を生成する。
#
# - Ruby のモジュールごとに static class を作り、メソッドを PascalCase で公開する
#   （`Hoge.find_index` -> `Hoge.FindIndex`、`valid?` -> `IsValid`）
# - raise は SpinelException、nil 許容は `long?` / `string?` など
# - 引数は呼び出しごとにアンマネージドメモリへコピーし（ArgBuffer）、呼び出し後に解放する
# - ネイティブライブラリ（bindings/native/<rid>/）は参照するアプリの出力ディレクトリへコピーされる
module Spinbind
  module Generator::Csharp
    KEYWORDS = ["abstract", "as", "base", "bool", "break", "byte", "case", "catch", "char", "checked",
                "class", "const", "continue", "decimal", "default", "delegate", "do", "double", "else",
                "enum", "event", "explicit", "extern", "false", "finally", "fixed", "float", "for",
                "foreach", "goto", "if", "implicit", "in", "int", "interface", "internal", "is", "lock",
                "long", "namespace", "new", "null", "object", "operator", "out", "override", "params",
                "private", "protected", "public", "readonly", "ref", "return", "sbyte", "sealed",
                "short", "sizeof", "stackalloc", "static", "string", "struct", "switch", "this", "throw",
                "true", "try", "typeof", "uint", "ulong", "unchecked", "unsafe", "ushort", "using",
                "virtual", "void", "volatile", "while"]

    C2CS = {
      "int64_t" => "long", "double" => "double", "uint8_t" => "byte", "size_t" => "nuint",
      "const uint8_t *" => "byte*", "const int64_t *" => "long*", "const double *" => "double*",
      "const uint8_t *const *" => "byte**", "const size_t *" => "nuint*",
      "int64_t *" => "long*", "double *" => "double*", "uint8_t *" => "byte*",
      "spb_bytes *" => "SpbBytes*", "spb_list *" => "SpbList*", "spb_error *" => "SpbError*",
      "void *" => "void*", "void **" => "void**", "void *const *" => "void**"
    }

    def self.ident(name)
      KEYWORDS.include?(name) ? "@" + name : name
    end

    # Ruby のメソッド名 -> C# のメソッド名
    def self.method_name(meth)
      return "Is" + Names.pascal(meth[0, meth.length - 1]) if meth.end_with?("?")
      return Names.pascal(meth[0, meth.length - 1]) + "Bang" if meth.end_with?("!")
      Names.pascal(meth)
    end

    def self.cs_type(t)
      return t.nullable ? t.cls + "?" : t.cls if t.obj?
      return t.nullable ? t.cls + "[]?" : t.cls + "[]" if t.kind == "obj_array"
      return "Dictionary<string, #{t.cls}>" + (t.nullable ? "?" : "") if t.kind == "str_obj_hash"
      return "Dictionary<long, #{t.cls}>" + (t.nullable ? "?" : "") if t.kind == "int_obj_hash"
      base = case t.kind
             when "int" then "long"
             when "float" then "double"
             when "bool" then "bool"
             when "str" then "string"
             when "int_array" then "long[]"
             when "float_array" then "double[]"
             when "str_array" then "string[]"
             else
               k = t.kind.start_with?("str_") ? "string" : "long"
               v = t.kind.end_with?("_str_hash") ? "string" : "long"
               "Dictionary<#{k}, #{v}>"
             end
      t.nullable ? base + "?" : base
    end

    # 引数の型（受け取りは広めにする）
    def self.cs_param_type(t)
      base = case t.kind
             when "str_array" then "IReadOnlyList<string>"
             when "obj_array" then "IReadOnlyList<#{t.cls}>"
             when "str_obj_hash" then "IEnumerable<KeyValuePair<string, #{t.cls}>>"
             when "int_obj_hash" then "IEnumerable<KeyValuePair<long, #{t.cls}>>"
             when "str_int_hash", "str_str_hash", "int_int_hash", "int_str_hash"
               k = t.kind.start_with?("str_") ? "string" : "long"
               v = t.kind.end_with?("_str_hash") ? "string" : "long"
               "IEnumerable<KeyValuePair<#{k}, #{v}>>"
             else
               return cs_type(t)
             end
      t.nullable ? base + "?" : base
    end

    def self.ffi_param(decl, e = nil)
      name = Generator::Shim.param_name(decl)
      ctype = decl[0, decl.length - name.length].strip
      # ブロック・Proc の関数（spb_<lib>_<func>_block / _proc）は、C の関数ポインタ型にする
      ct = ctype.end_with?("_block") && !e.nil? ? block_fp_type(e) : C2CS[ctype]
      if ctype.end_with?("_proc") && !e.nil?
        pp = e.own_params.find { |x| x.ty.proc? && x.name == name }
        ct = sig_fp_type(pp.ty.sig) unless pp.nil?
      end
      ct = "delegate* unmanaged[Cdecl]<void*, void>" if ctype == "spb_release_fn"
      raise Error, "内部エラー: C# に変換できない C の型 `#{ctype}`" if ct.nil?
      ct + " " + ident(name)
    end

    def self.generate(config, model)
      dir = File.join(config.out_dir, "csharp")
      Util.mkdir_p(dir)
      # 前回の生成物を消す。モジュールやクラスを外したり名前空間を変えたりすると、古い <名前>.g.cs が
      # SDK の既定の glob でコンパイルされたり、csproj が 2 つ並んでビルドできなくなったりするため。
      # 消すのは spinbind が作る名前のファイルだけ（bin/ obj/ やほかのファイルには触れない）
      Dir.children(dir).each do |f|
        path = File.join(dir, f)
        File.delete(path) if File.file?(path) && (f.end_with?(".g.cs") || f.end_with?(".csproj"))
      end
      ns = config.csharp_namespace
      File.write(File.join(dir, ns + ".csproj"), csproj(config))
      File.write(File.join(dir, "Native.g.cs"), native_cs(config, model))
      mods = []
      model.functions.each { |e| mods.push(e.mod) unless mods.include?(e.mod) }
      mods.each do |m|
        File.write(File.join(dir, m + ".g.cs"), module_cs(config, m, model.functions.select { |e| e.mod == m }))
      end
      procs = model.entries.select { |e| e.ret.proc? }
      File.write(File.join(dir, "Procs.g.cs"), procs_cs(config, model, procs)) unless procs.empty?
      model.classes.each do |c|
        File.write(File.join(dir, c + ".g.cs"), class_cs(config, model, c))
      end
      dir
    end

    def self.csproj(config)
      lib = config.lib_name
      ns = config.csharp_namespace
      items = ""
      config.platforms.each do |pf|
        # iOS と Android は C# の対象にしない（.NET の iOS 向け・Android 向けは扱わない）
        next if pf == "ios" || pf == "android"
        if pf == "windows"
          f = "win-x64/#{lib}.dll"
          items += "    <None Include=\"../native/#{f}\" Link=\"#{lib}.dll\" Condition=\"Exists('../native/#{f}') And $([MSBuild]::IsOSPlatform('Windows'))\" CopyToOutputDirectory=\"PreserveNewest\" Visible=\"false\" />\n"
        else
          # 実行する OS と CPU のものだけをコピーする（.NET は lib<lib>.so / lib<lib>.dylib を名前で探す）
          os, dir, file = pf == "macos" ? ["OSX", "osx", "lib#{lib}.dylib"] : ["Linux", "linux", "lib#{lib}.so"]
          ["x64", "arm64"].each do |a|
            f = "#{dir}-#{a}/#{file}"
            items += "    <None Include=\"../native/#{f}\" Link=\"#{file}\" Condition=\"Exists('../native/#{f}') And $([MSBuild]::IsOSPlatform('#{os}')) And '$([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture)' == '#{a == "x64" ? "X64" : "Arm64"}'\" CopyToOutputDirectory=\"PreserveNewest\" Visible=\"false\" />\n"
          end
        end
      end
      <<XML
<!-- Generated by spinbind. Do not edit. -->
<Project Sdk="Microsoft.NET.Sdk">

  <PropertyGroup>
    <TargetFramework>net10.0</TargetFramework>
    <Nullable>enable</Nullable>
    <AllowUnsafeBlocks>true</AllowUnsafeBlocks>
    <RootNamespace>#{ns}</RootNamespace>
    <AssemblyName>#{ns}</AssemblyName>
  </PropertyGroup>

  <!-- ネイティブライブラリ。参照するアプリの出力ディレクトリにコピーされる -->
  <ItemGroup>
#{items}  </ItemGroup>

</Project>
XML
    end

    def self.native_cs(config, model)
      lib = config.lib_name
      ns = config.csharp_namespace
      decls = ""
      model.entries.each do |e|
        params = Generator::Shim.all_params(lib, e).map { |d| ffi_param(d, e) }
        decls += "        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]\n"
        decls += "        internal static extern int #{Names.shim_func(lib, e)}(#{params.join(", ")});\n\n"
      end
      <<CS
// <auto-generated>Generated by spinbind. Do not edit.</auto-generated>
#nullable enable
using System;
using System.Collections.Generic;
using System.Runtime.ExceptionServices;
using System.Runtime.InteropServices;
using System.Text;

// ネイティブライブラリは、このアセンブリと同じディレクトリ（csproj が出力ディレクトリにコピーする）からだけ読む。
// Windows の既定の探索順（PATH やカレントディレクトリ）に置かれた同じ名前の DLL を読み込まないため（DLL の乗っ取りを防ぐ）。
// System32 はその先の探索を Windows のシステムのディレクトリだけにするための指定（Linux / macOS では無視される）。
// この属性はクラスには付けられないので、アセンブリに付ける（このアセンブリの DllImport すべてに効く）
[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]

namespace #{ns}
{
    /// <summary>Ruby 側で raise された例外</summary>
    public sealed class SpinelException : Exception
    {
        /// <summary>例外クラス名（ArgumentError など）</summary>
        public string ClassName { get; }

        /// <summary>Ruby の例外メッセージ</summary>
        public string RubyMessage { get; }

        public SpinelException(string className, string message)
            : base(className + ": " + message)
        {
            ClassName = className;
            RubyMessage = message;
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    internal unsafe struct SpbBytes
    {
        public byte* Ptr;
        public nuint Len;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal unsafe struct SpbList
    {
        public void* Ptr;
        public nuint Len;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct SpbError
    {
        public SpbBytes Cls;
        public SpbBytes Msg;
    }

    internal static unsafe class Native
    {
        internal const string Lib = "#{lib}";

#{decls}        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
        internal static extern void* spb_#{lib}_alloc(nuint n);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
        internal static extern void spb_#{lib}_free(void* ptr);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
        internal static extern void spb_#{lib}_error_free(SpbError* err);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
        internal static extern void spb_#{lib}_retain(void* handle);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
        internal static extern void spb_#{lib}_release(void* handle);
#{model.classes.empty? ? "" : "\n        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]\n        internal static extern int spb_#{lib}_class_of(void* handle);\n\n        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]\n        internal static extern int spb_#{lib}_is_a(void* handle, int cls);\n"}    }

    /// <summary>Ruby オブジェクトへの参照。解放されると Ruby 側で GC の対象になる（Dispose し忘れてもファイナライザで解放される）</summary>
    internal sealed unsafe class SpbHandle : SafeHandle
    {
        internal SpbHandle(IntPtr h) : base(IntPtr.Zero, true) { SetHandle(h); }

        public override bool IsInvalid => handle == IntPtr.Zero;

        protected override bool ReleaseHandle()
        {
            Native.spb_#{lib}_release((void*)handle);
            return true;
        }
    }

    internal static unsafe class Interop
    {
        private static readonly UTF8Encoding Strict = new UTF8Encoding(false, true);

        internal static void Check(int rc, SpbError* err)
        {
            if (rc == 0) return;
            string cls = Lossy(err->Cls);
            string msg = Lossy(err->Msg);
            Native.spb_#{lib}_error_free(err);
            throw new SpinelException(cls, msg);
        }

        private static string Lossy(SpbBytes b) =>
            b.Ptr == null || b.Len == 0 ? "" : Encoding.UTF8.GetString(b.Ptr, checked((int)b.Len));

        private static string Decode(byte* p, nuint len, string what = "returned from Ruby")
        {
            if (len == 0) return "";
            try
            {
                return Strict.GetString(p, checked((int)len));
            }
            catch (DecoderFallbackException e)
            {
                throw new SpinelException("EncodingError", "spinbind: string " + what + " is not valid UTF-8: " + e.Message);
            }
        }

        /// <summary>ブロックの文字列の引数</summary>
        internal static string BlockStr(byte* p, nuint len) => Decode(p, len, "passed to the block");

        /// <summary>ブロックの引数のハンドル（借りたもの）に参照を 1 つ足して返す（SpbWrap で包む）</summary>
        internal static IntPtr Retained(void* h)
        {
            Native.spb_#{lib}_retain(h);
            return (IntPtr)h;
        }

        /// <summary>spb_#{lib}_alloc で確保して UTF-8 で書く（shim がコピーして解放する）。不正な UTF-16 は例外</summary>
        internal static SpbBytes AllocUtf8(string? s)
        {
            if (s is null) throw new InvalidOperationException("spinbind: the block returned null for a String");
            int n = Strict.GetByteCount(s);
            byte* p = (byte*)Native.spb_#{lib}_alloc((nuint)n);
            if (p == null) throw new OutOfMemoryException();
            if (n > 0) fixed (char* c = s) Strict.GetBytes(c, s.Length, p, n);
            return new SpbBytes { Ptr = p, Len = (nuint)n };
        }

        /// <summary>例外を投げない UTF-8 の書き込み（ブロックの例外の cls / msg 用）。確保できなければ空</summary>
        internal static SpbBytes AllocLossy(string s)
        {
            int n = Encoding.UTF8.GetByteCount(s);
            byte* p = (byte*)Native.spb_#{lib}_alloc((nuint)n);
            if (p == null) return default;
            if (n > 0) fixed (char* c = s) Encoding.UTF8.GetBytes(c, s.Length, p, n);
            return new SpbBytes { Ptr = p, Len = (nuint)n };
        }

        internal static string TakeString(SpbBytes b)
        {
            try { return Decode(b.Ptr, b.Len); }
            finally { Native.spb_#{lib}_free(b.Ptr); }
        }

        internal static long[] TakeLongs(SpbList l)
        {
            try
            {
                var a = new long[checked((int)l.Len)];
                if (a.Length > 0) new ReadOnlySpan<long>(l.Ptr, a.Length).CopyTo(a);
                return a;
            }
            finally { Native.spb_#{lib}_free(l.Ptr); }
        }

        internal static double[] TakeDoubles(SpbList l)
        {
            try
            {
                var a = new double[checked((int)l.Len)];
                if (a.Length > 0) new ReadOnlySpan<double>(l.Ptr, a.Length).CopyTo(a);
                return a;
            }
            finally { Native.spb_#{lib}_free(l.Ptr); }
        }

        internal static IntPtr[] TakeHandles(SpbList l)
        {
            try
            {
                var a = new IntPtr[checked((int)l.Len)];
                for (int i = 0; i < a.Length; i++) a[i] = (IntPtr)((void**)l.Ptr)[i];
                return a;
            }
            finally { Native.spb_#{lib}_free(l.Ptr); }
        }

        internal static string[] TakeStrings(SpbList l)
        {
            try
            {
                var t = (SpbBytes*)l.Ptr;
                var a = new string[checked((int)l.Len)];
                for (int i = 0; i < a.Length; i++) a[i] = Decode(t[i].Ptr, t[i].Len);
                return a;
            }
            finally { Native.spb_#{lib}_free(l.Ptr); }
        }

        internal static Dictionary<TK, TV> ToDict<TK, TV>(TK[] keys, TV[] vals) where TK : notnull
        {
            var d = new Dictionary<TK, TV>(keys.Length);
            for (int i = 0; i < keys.Length; i++) d[keys[i]] = vals[i];
            return d;
        }

        internal static KeyValuePair<TK, TV>[] Pairs<TK, TV>(IEnumerable<KeyValuePair<TK, TV>>? e) =>
            // Enumerable.ToArray は ICollection（Dictionary など）なら要素数を見て 1 回のコピーで済ませる
            e is null ? Array.Empty<KeyValuePair<TK, TV>>() : System.Linq.Enumerable.ToArray(e);

        internal static TK[] Keys<TK, TV>(KeyValuePair<TK, TV>[] p)
        {
            var a = new TK[p.Length];
            for (int i = 0; i < p.Length; i++) a[i] = p[i].Key;
            return a;
        }

        internal static TV[] Values<TK, TV>(KeyValuePair<TK, TV>[] p)
        {
            var a = new TV[p.Length];
            for (int i = 0; i < p.Length; i++) a[i] = p[i].Value;
            return a;
        }
    }

#{model.entries.any? { |e| e.block } ? block_state_cs(lib) : ""}#{model.entries.any? { |e| e.own_params.any? { |p| p.ty.proc? } } ? proc_state_cs : ""}    /// <summary>1 回の呼び出しの引数を置くアンマネージドメモリ。Dispose でまとめて解放する</summary>
    internal sealed unsafe class ArgBuffer : IDisposable
    {
        private readonly List<IntPtr> _allocs = new List<IntPtr>();
        private readonly List<SafeHandle> _refs = new List<SafeHandle>();

        // 不正な UTF-16（対になっていないサロゲート）は U+FFFD に置き換えず例外にする
        // （戻り値の側も、不正な UTF-8 は EncodingError にしている）
        private static readonly UTF8Encoding Strict = new UTF8Encoding(false, true);

        private void* Alloc(nuint size)
        {
            void* p = NativeMemory.Alloc(size == 0 ? 1 : size);
            _allocs.Add((IntPtr)p);
            return p;
        }

        public byte* Utf8(string? s, out nuint len)
        {
            if (s is null) { len = 0; return null; }
            // 長さを数えてから、アンマネージドメモリへ直接書く（managed の byte[] を経由しない）
            int n = Strict.GetByteCount(s);
            byte* p = (byte*)Alloc((nuint)n);
            if (n > 0) fixed (char* c = s) Strict.GetBytes(c, s.Length, p, n);
            len = (nuint)n;
            return p;
        }

        public long* Longs(long[]? a, out nuint len)
        {
            if (a is null) { len = 0; return null; }
            len = (nuint)a.Length;
            long* p = (long*)Alloc(len * sizeof(long));
            a.CopyTo(new Span<long>(p, a.Length));
            return p;
        }

        public double* Doubles(double[]? a, out nuint len)
        {
            if (a is null) { len = 0; return null; }
            len = (nuint)a.Length;
            double* p = (double*)Alloc(len * sizeof(double));
            a.CopyTo(new Span<double>(p, a.Length));
            return p;
        }

        public byte** Strings(IReadOnlyList<string>? a, out nuint* lens, out nuint len)
        {
            int n = a is null ? 0 : a.Count;
            len = (nuint)n;
            byte** ptrs = (byte**)Alloc((nuint)n * (nuint)sizeof(byte*));
            lens = (nuint*)Alloc((nuint)n * (nuint)sizeof(nuint));
            // 中身は 1 つの領域にまとめる（要素ごとに確保しない）
            nuint total = 0;
            for (int i = 0; i < n; i++)
            {
                string s = a![i];
                if (s is null) throw new ArgumentNullException(nameof(a), "null element");
                lens[i] = (nuint)Strict.GetByteCount(s);
                total += lens[i];
            }
            byte* buf = (byte*)Alloc(total);
            for (int i = 0; i < n; i++)
            {
                // 数え直した後に要素が変わっていても、GetBytes は書き込み先の長さを超えない（超えるなら例外）
                string s = a![i];
                int l = (int)lens[i];
                if (l > 0) fixed (char* c = s) Strict.GetBytes(c, s.Length, buf, l);
                ptrs[i] = buf;
                buf += l;
            }
            return ptrs;
        }

        /// <summary>n 個のハンドルを置く領域</summary>
        public void** Ptrs(int n) => (void**)Alloc((nuint)n * (nuint)sizeof(void*));

        /// <summary>呼び出しの間 h が解放されないよう参照を増やし、ハンドルを返す（Dispose で戻す）</summary>
        public void* Ref(SafeHandle h)
        {
            bool ok = false;
            h.DangerousAddRef(ref ok);
            if (ok) _refs.Add(h);
            return (void*)h.DangerousGetHandle();
        }

        public void Dispose()
        {
            foreach (var p in _allocs) NativeMemory.Free((void*)p);
            _allocs.Clear();
            foreach (var h in _refs) h.DangerousRelease();
            _refs.Clear();
        }
    }
}
CS
    end

    # メソッドが返した Proc を包むクラス。中身はファサードの Proc の表の番号で、Invoke で呼び、Dispose（か GC のファイナライザ）で手放す
    def self.procs_cs(config, model, entries)
      lib = config.lib_name
      ns = config.csharp_namespace
      body = ""
      entries.each do |e|
        name = Names.proc_struct(e)
        c = model.proc_fn(e, "proc_call")
        d = model.proc_fn(e, "proc_drop")
        t = e.ret
        rbs = (t.nullable ? t.rbs[1, t.rbs.length - 3] : t.rbs).gsub("<", "&lt;").gsub(">", "&gt;")
        body += <<CS
    /// <summary><c>#{e.ruby_name}</c> が返す Proc（<c>#{rbs}</c>）。<see cref="Invoke"/> で呼ぶ。Dispose で手放す（コアの GC の対象に戻る）</summary>
    public sealed unsafe class #{name} : IDisposable
    {
        private long _id;

        internal #{name}(long id) { _id = id; }

        ~#{name}() { Release(); }

        public void Dispose()
        {
            Release();
            GC.SuppressFinalize(this);
        }

        private long Id()
        {
            long id = System.Threading.Interlocked.Read(ref _id);
            if (id == 0) throw new ObjectDisposedException(nameof(#{name}));
            return id;
        }

        private void Release()
        {
            long id = System.Threading.Interlocked.Exchange(ref _id, 0);
            if (id == 0) return;
            SpbError spbErr = default;
            if (Native.#{Names.shim_func(lib, d)}(id, &spbErr) != 0) Native.spb_#{lib}_error_free(&spbErr);
        }

#{method_cs(lib, c, ns).chomp}
    }

CS
      end
      <<CS
// <auto-generated>Generated by spinbind. Do not edit.</auto-generated>
#nullable enable
using System;
using System.Collections.Generic;

namespace #{ns}
{
#{body.chomp}
}
CS
    end

    def self.module_cs(config, mod, entries)
      body = ""
      taken = entries.map { |e| method_name(e.meth) }
      entries.each { |e| body += method_cs(config.lib_name, e, config.csharp_namespace, false, taken) }
      <<CS
// <auto-generated>Generated by spinbind. Do not edit.</auto-generated>
#nullable enable
using System;
using System.Collections.Generic;

namespace #{config.csharp_namespace}
{
    /// <summary>Ruby の <c>#{mod}</c> モジュール</summary>
    public static unsafe class #{mod}
    {
#{body.chomp}
    }
}
CS
    end

    def self.class_cs(config, model, cls)
      lib = config.lib_name
      body = ""
      # このクラスで使える（祖先から継承するものも含む）メソッドの名前。async 版の名前とぶつかるかを見る
      taken = ([cls] + model.ancestors(cls)).map { |c| model.members(c).select { |x| x.role == "method" || x.role == "cmethod" }.map { |x| method_name(x.rmeth) } }.flatten
      # 公開された祖先にある名前のメソッドは、継承して使う（Ruby 側で子の実装に振り分けられる）
      model.members(cls).each do |e|
        next if e.role == "method" && model.inherited_member?(cls, e.rmeth)
        # 祖先と同じ名前のクラスメソッドは new で隠す（子から呼ぶと Ruby 側も子から呼ぶので、継承では済まない）
        hide = e.role == "cmethod" && model.ancestors(cls).any? { |a| model.members(a).any? { |x| x.role == "cmethod" && x.rmeth == e.rmeth } }
        body += method_cs(lib, e, config.csharp_namespace, hide, taken)
      end
      parent = model.parent(cls)
      sealed = model.subclasses?(cls) ? "" : "sealed "
      # 返ったハンドルを、実際のクラス（一番近い公開クラス）のオブジェクトとして包む
      kids = model.self_and_descendants(cls).select { |c| c != cls }
      wrap_new = parent == "" ? "" : "new "
      wrap = if kids.empty?
               "        internal static #{wrap_new}#{cls} SpbWrap(IntPtr h) => new #{cls}(new SpbHandle(h));\n"
             else
               cases = kids.map { |k| "                case #{model.class_index(k)}: return new #{k}(sh);\n" }.join
               "        internal static #{wrap_new}#{cls} SpbWrap(IntPtr h)\n        {\n            var sh = new SpbHandle(h);\n" \
                 "            switch (Native.spb_#{lib}_class_of((void*)h))\n            {\n#{cases}" \
                 "                default: return new #{cls}(sh);\n            }\n        }\n"
             end
      if parent != ""
        return <<CS
// <auto-generated>Generated by spinbind. Do not edit.</auto-generated>
#nullable enable
using System;
using System.Collections.Generic;

namespace #{config.csharp_namespace}
{
    /// <summary>Ruby の <c>#{cls}</c> クラス（<c>#{parent}</c> の子クラス）のインスタンス（への参照）。使い終わったら Dispose する</summary>
    public #{sealed}unsafe class #{cls} : #{parent}
    {
        internal #{cls}(SpbHandle h) : base(h) { }

#{wrap}
#{body.chomp}
    }
}
CS
      end
      <<CS
// <auto-generated>Generated by spinbind. Do not edit.</auto-generated>
#nullable enable
using System;
using System.Collections.Generic;

namespace #{config.csharp_namespace}
{
    /// <summary>Ruby の <c>#{cls}</c> クラスのインスタンス（への参照）。使い終わったら Dispose する</summary>
    public #{sealed}unsafe class #{cls} : IDisposable
    {
        internal readonly SpbHandle Spb;

        internal #{cls}(SpbHandle h) { Spb = h; }

#{wrap}
        /// <summary>参照を手放す。最後の参照が手放されると Ruby 側で GC の対象になる</summary>
        public void Dispose() => Spb.Dispose();

        /// <summary>同じ Ruby オブジェクトを指しているか（Ruby の <c>equal?</c>）</summary>
        public bool SameObject(#{cls} other)
        {
            ArgumentNullException.ThrowIfNull(other);
            return Spb.DangerousGetHandle() == other.Spb.DangerousGetHandle();
        }

#{body.chomp}
    }
}
CS
    end

    # ns は C# の名前空間。戻り値を包むクラスは global:: から書く（Zoo.Dog のように、モジュールに
    # クラスと同じ名前のメソッドがあると、Dog.SpbWrap の Dog がメソッドとして解決されるため）
    # taken: 同じ型（と祖先）のメソッドの名前。<名前>Async がこの中にあれば、async 版は作らない（警告を出す）
    def self.method_cs(lib, e, ns, hide = false, taken = [])
      sig = []
      pre = []
      args = []
      refs = []   # 呼び出し中に解放されないよう DangerousAddRef する SafeHandle（[式, nil 許容か]）
      needs_buf = false
      procs_cs = ""   # Proc 型の引数の中継のメソッド
      late = []       # ネイティブの呼び出しの直前に置く文（Proc の GCHandle。ほかの引数の検査で例外になっても漏らさない）
      if e.role == "method"
        refs.push(["Spb", false])
        args.push("(void*)Spb.DangerousGetHandle()")
      end
      # 返した Proc の番号（Dispose 済みなら ObjectDisposedException）
      args.push("Id()") if e.role == "proc_call"
      e.host_params.each do |p|
        n = ident(Names.camel(p.name))
        x = Names.camel(p.name)
        t = p.ty
        if t.proc?
          procs_cs += proc_param(e, p, n, ns, sig, pre, late, args)
          next
        end
        sig.push(cs_param_type(t) + " " + n)
        nil_flag = "(byte)(#{n} is null ? 1 : 0)"
        # null 非許容の参照型に null が来たら、Ruby に渡す前に止める
        if !t.nullable && !["int", "float", "bool"].include?(t.kind)
          pre.push("ArgumentNullException.ThrowIfNull(#{n});")
        end
        case t.kind
        when "int", "float"
          args.push(t.nullable ? "#{n}.GetValueOrDefault()" : n)
          args.push(nil_flag) if t.nullable
          next
        when "bool"
          args.push("(byte)(#{n} ? 1 : 0)")
          next
        when "obj"
          refs.push(["#{n}.Spb", t.nullable])
          args.push(t.nullable ? "#{n} is null ? null : (void*)#{n}.Spb.DangerousGetHandle()" : "(void*)#{n}.Spb.DangerousGetHandle()")
          next
        when "str"
          pre.push("byte* p_#{x} = spbArgs.Utf8(#{n}, out nuint n_#{x});")
          args.push("p_#{x}", "n_#{x}")
        when "int_array"
          pre.push("long* p_#{x} = spbArgs.Longs(#{n}, out nuint n_#{x});")
          args.push("p_#{x}", "n_#{x}")
        when "float_array"
          pre.push("double* p_#{x} = spbArgs.Doubles(#{n}, out nuint n_#{x});")
          args.push("p_#{x}", "n_#{x}")
        when "str_array"
          pre.push("byte** p_#{x} = spbArgs.Strings(#{n}, out nuint* l_#{x}, out nuint n_#{x});")
          args.push("p_#{x}", "l_#{x}", "n_#{x}")
        when "int_obj_hash"
          # 値の SafeHandle は呼び出しの間だけ参照を増やす（spbArgs の Dispose で戻す）
          pre.push("var kv_#{x} = Interop.Pairs(#{n});",
                   "long* pk_#{x} = spbArgs.Longs(Interop.Keys(kv_#{x}), out nuint n_#{x});",
                   "void** pv_#{x} = spbArgs.Ptrs(kv_#{x}.Length);",
                   "for (int i = 0; i < kv_#{x}.Length; i++) pv_#{x}[i] = spbArgs.Ref((kv_#{x}[i].Value ?? throw new ArgumentNullException(nameof(#{n}), \"null value\")).Spb);")
          args.push("pk_#{x}", "pv_#{x}", "n_#{x}")
        when "str_obj_hash"
          # 値の SafeHandle は呼び出しの間だけ参照を増やす（spbArgs の Dispose で戻す）
          pre.push("var kv_#{x} = Interop.Pairs(#{n});",
                   "byte** pk_#{x} = spbArgs.Strings(Interop.Keys(kv_#{x}), out nuint* lk_#{x}, out nuint n_#{x});",
                   "void** pv_#{x} = spbArgs.Ptrs(kv_#{x}.Length);",
                   "for (int i = 0; i < kv_#{x}.Length; i++) pv_#{x}[i] = spbArgs.Ref((kv_#{x}[i].Value ?? throw new ArgumentNullException(nameof(#{n}), \"null value\")).Spb);")
          args.push("pk_#{x}", "lk_#{x}", "pv_#{x}", "n_#{x}")
        when "obj_array"
          # 各要素の SafeHandle は呼び出しの間だけ参照を増やす（spbArgs の Dispose で戻す）
          pre.push("int c_#{x} = #{n}?.Count ?? 0;",
                   "void** p_#{x} = spbArgs.Ptrs(c_#{x});",
                   "for (int i = 0; i < c_#{x}; i++) p_#{x}[i] = spbArgs.Ref((#{n}![i] ?? throw new ArgumentNullException(nameof(#{n}), \"null element\")).Spb);")
          args.push("p_#{x}", "(nuint)c_#{x}")
        else
          pre.push("var kv_#{x} = Interop.Pairs(#{n});")
          if t.kind.start_with?("str_")
            pre.push("byte** pk_#{x} = spbArgs.Strings(Interop.Keys(kv_#{x}), out nuint* lk_#{x}, out nuint n_#{x});")
            args.push("pk_#{x}", "lk_#{x}")
          else
            pre.push("long* pk_#{x} = spbArgs.Longs(Interop.Keys(kv_#{x}), out nuint n_#{x});")
            args.push("pk_#{x}")
          end
          if t.kind.end_with?("_str_hash")
            pre.push("byte** pv_#{x} = spbArgs.Strings(Interop.Values(kv_#{x}), out nuint* lv_#{x}, out _);")
            args.push("pv_#{x}", "lv_#{x}")
          else
            pre.push("long* pv_#{x} = spbArgs.Longs(Interop.Values(kv_#{x}), out _);")
            args.push("pv_#{x}")
          end
          args.push("n_#{x}")
        end
        needs_buf = true
        args.push(nil_flag) if t.nullable
      end

      bl = e.block ? block_param(lib, e, ns, sig, pre, args) : nil

      r = e.ret
      outs = []
      ret = []
      case r.kind
      when "void"
        nil
      when "proc"
        # 返した Proc の番号（nil なら 0）を、Dispose で手放すクラスに包む
        outs.push("long spbOut = 0;")
        args.push("&spbOut")
        ret.push("if (spbOut == 0) return null;") if r.nullable
        ret.push("return new global::#{ns}.#{Names.proc_struct(e)}(spbOut);")
      when "int", "float"
        outs.push("#{r.kind == "int" ? "long" : "double"} spbOut = default;")
        args.push("&spbOut")
        ret.push("return spbOut;")
      when "bool"
        outs.push("byte spbOut = 0;")
        args.push("&spbOut")
        ret.push("return spbOut != 0;")
      when "obj"
        # 返ったハンドルは参照を 1 つ持っているので、そのまま SafeHandle に包む
        outs.push("void* spbOut = null;")
        args.push("&spbOut")
        ret.push("if (spbOut == null) return null;") if r.nullable
        ret.push(e.role == "ctor" ? "return (IntPtr)spbOut;" : "return global::#{ns}.#{r.cls}.SpbWrap((IntPtr)spbOut);")
      when "str"
        outs.push("SpbBytes spbOut = default;")
        args.push("&spbOut")
        ret.push("return Interop.TakeString(spbOut);")
      when "int_obj_hash"
        # キーは整数なので変換で例外にならない。値は実際のクラスのオブジェクトとして包む
        outs.push("SpbList spbOutKeys = default;", "SpbList spbOutVals = default;")
        args.push("&spbOutKeys", "&spbOutVals")
        ret.push("var spbHs = Interop.TakeHandles(spbOutVals);",
                 "var spbObjs = new #{r.cls}[spbHs.Length];",
                 "for (int i = 0; i < spbHs.Length; i++) spbObjs[i] = global::#{ns}.#{r.cls}.SpbWrap(spbHs[i]);",
                 "return Interop.ToDict(Interop.TakeLongs(spbOutKeys), spbObjs);")
      when "str_obj_hash"
        # 値のハンドルを先に SafeHandle に包む。キーの変換で例外になったら、それを Dispose してから投げる
        outs.push("SpbList spbOutKeys = default;", "SpbList spbOutVals = default;")
        args.push("&spbOutKeys", "&spbOutVals")
        ret.push("var spbHs = Interop.TakeHandles(spbOutVals);",
                 "var spbObjs = new #{r.cls}[spbHs.Length];",
                 "for (int i = 0; i < spbHs.Length; i++) spbObjs[i] = global::#{ns}.#{r.cls}.SpbWrap(spbHs[i]);",
                 "string[] spbKeys;",
                 "try { spbKeys = Interop.TakeStrings(spbOutKeys); }",
                 "catch { foreach (var o in spbObjs) o.Dispose(); throw; }",
                 "return Interop.ToDict(spbKeys, spbObjs);")
      when "obj_array"
        # 返ったハンドルはそれぞれ参照を 1 つ持っているので、そのまま SafeHandle に包む
        outs.push("SpbList spbOut = default;")
        args.push("&spbOut")
        ret.push("var spbHs = Interop.TakeHandles(spbOut);",
                 "var spbRes = new #{r.cls}[spbHs.Length];",
                 "for (int i = 0; i < spbHs.Length; i++) spbRes[i] = global::#{ns}.#{r.cls}.SpbWrap(spbHs[i]);",
                 "return spbRes;")
      when "int_array", "float_array", "str_array"
        outs.push("SpbList spbOut = default;")
        args.push("&spbOut")
        fn = { "int_array" => "TakeLongs", "float_array" => "TakeDoubles", "str_array" => "TakeStrings" }[r.kind]
        ret.push("return Interop.#{fn}(spbOut);")
      else
        outs.push("SpbList spbOutKeys = default;", "SpbList spbOutVals = default;")
        args.push("&spbOutKeys", "&spbOutVals")
        kf = r.kind.start_with?("str_") ? "TakeStrings" : "TakeLongs"
        vf = r.kind.end_with?("_str_hash") ? "TakeStrings" : "TakeLongs"
        kt = r.kind.start_with?("str_") ? "string[]" : "long[]"
        # キーの変換（UTF-8 の検査）で例外になっても、値の領域を解放してから投げる
        ret.push("#{kt} spbKeys;",
                 "try { spbKeys = Interop.#{kf}(spbOutKeys); }",
                 "catch { Native.spb_#{lib}_free(spbOutVals.Ptr); throw; }",
                 "var spbVals = Interop.#{vf}(spbOutVals);",
                 "return Interop.ToDict(spbKeys, spbVals);")
      end
      if r.nullable && !r.obj? && !r.proc?
        outs.push("byte spbOutNil = 0;")
        args.push("&spbOutNil")
        if r.kind == "int" || r.kind == "float"
          ret = ["if (spbOutNil != 0) return null;", "return spbOut;"]
        else
          ret.unshift("if (spbOutNil != 0) return null;")
        end
      end
      outs.push("SpbError spbErr = default;")
      args.push("&spbErr")

      lines = []
      lines.push("using var spbArgs = new ArgBuffer();") if needs_buf
      lines.concat(pre)
      lines.concat(outs)
      call = late + ["int spbRc = Native.#{Names.shim_func(lib, e)}(#{args.join(", ")});"]
      call.push("spbBlk.Done(spbRc, &spbErr);") if e.block
      call += ["Interop.Check(spbRc, &spbErr);"] + ret
      if refs.empty?
        lines.concat(call)
      else
        # 呼び出し中に別スレッドから Dispose されても、ハンドルが解放されないようにする
        refs.each_with_index { |_, i| lines.push("bool spbRef#{i} = false;") }
        lines.push("try")
        lines.push("{")
        refs.each_with_index do |rf, i|
          add = "#{rf[0]}.DangerousAddRef(ref spbRef#{i});"
          lines.push("    " + (rf[1] ? "if (#{rf[0].sub(".Spb", "")} is not null) #{add}" : add))
        end
        call.each { |l| lines.push("    " + l) }
        lines.push("}")
        lines.push("finally")
        lines.push("{")
        # spbRef が true なら参照は null ではない（nil 許容でも ! で警告を抑える）
        refs.each_with_index { |rf, i| lines.push("    if (spbRef#{i}) #{rf[1] ? rf[0].sub(".Spb", "!.Spb") : rf[0]}.DangerousRelease();") }
        lines.push("}")
      end
      bdoc = e.block ? " { (#{e.block.params.map { |t| t.rbs }.join(", ")}) -> #{e.block.ret.rbs} }" : ""
      rbs = "(#{e.host_params.map { |p| p.ty.rbs }.join(", ")})#{bdoc} -> #{r.rbs}"
      rtype = r.void? ? "void" : (r.proc? ? Names.proc_struct(e) + (r.nullable ? "?" : "") : cs_type(r))
      doc = "        /// <summary><c>#{e.ruby_name}</c>: <c>#{rbs.gsub("<", "&lt;").gsub(">", "&gt;")}</c></summary>\n"
      if e.block
        doc += "        /// <remarks>ブロックはこの呼び出しの中で、呼び出したスレッドで実行される。ブロックが投げた例外は Ruby の例外になり、\n" \
               "        /// 呼び出しが失敗したときは、ブロックが投げた元の例外が投げ直される</remarks>\n"
      end
      if e.host_params.any? { |x| x.ty.proc? }
        doc += "        /// <remarks>Proc 型の引数のデリゲートはコアが保存し、後で呼ぶ。ホストの呼び出しの中で呼ばれたら呼び出したスレッドで、\n" \
               "        /// コアの Thread から呼ばれたらその Thread で実行される。投げた例外は Ruby の例外になる。\n" \
               "        /// コアが手放すと（GC で回収されると）デリゲートへの参照が外れる</remarks>\n"
      end
      doc += "        /// <exception cref=\"SpinelException\">Ruby 側で例外が raise されたとき</exception>\n"
      body = lines.map { |l| "            " + l }.join("\n")
      if e.role == "ctor"
        # コンストラクタ: ハンドルを作る静的メソッドと、それを包む public コンストラクタ
        names = e.host_params.map { |p| ident(Names.camel(p.name)) }
        return doc + "        public #{e.cls}(#{sig.join(", ")}) : this(new SpbHandle(SpbNew(#{names.join(", ")}))) { }\n\n" \
               "        private static IntPtr SpbNew(#{sig.join(", ")})\n        {\n#{body}\n        }\n\n" + procs_cs
      end
      mod = e.role == "method" || e.role == "proc_call" ? "public" : (hide ? "public static new" : "public static")
      name = method_name(e.role == "fn" ? e.meth : e.rmeth)
      name = "Invoke" if e.role == "proc_call"
      out = doc + "        #{mod} #{rtype} #{name}(#{sig.join(", ")})\n        {\n#{body}\n        }\n\n" + (bl.nil? ? "" : bl) + procs_cs
      # async 版（XxxAsync）: スレッドプールで同期版を呼ぶ。返した Proc の呼び出しと、ブロックを取るものは作らない
      # （ブロックは呼び出したスレッドで動く約束なので、スレッドプールで動かす async 版と合わない）
      return out if e.role == "proc_call" || e.block
      if taken.include?(name + "Async")
        $stderr.puts "spinbind: 警告: C# の #{e.ruby_name} の async 版 #{name}Async は、同じ名前のメソッドがあるので作りません"
        return out
      end
      task = "global::System.Threading.Tasks.Task"
      names = e.host_params.map { |p| ident(Names.camel(p.name)) }
      out + "        /// <summary><c>#{e.ruby_name}</c> の async 版（スレッドプールで <see cref=\"#{name}\"/> を呼ぶ）</summary>\n" \
            "        #{mod} #{rtype == "void" ? task : "#{task}<#{rtype}>"} #{name}Async(#{sig.join(", ")}) => #{task}.Run(() => #{name}(#{names.join(", ")}));\n\n"
    end

    # ---- ブロック ----

    def self.block_arg_type(t)
      { "int" => "long", "float" => "double", "bool" => "bool", "str" => "string" }[t.kind] || t.cls
    end

    # ブロックのデリゲートの型（Action<...> / Func<..., R>）
    def self.block_delegate(e)
      sig_delegate(e.block)
    end

    def self.sig_delegate(bsig)
      ps = bsig.params.map { |t| block_arg_type(t) }
      if bsig.ret.kind == "void"
        ps.empty? ? "Action" : "Action<#{ps.join(", ")}>"
      else
        "Func<#{(ps + [block_arg_type(bsig.ret)]).join(", ")}>"
      end
    end

    # 中継のメソッドの材料: [C の引数, デリゲートに渡す引数, 呼び出しの式から本体の文を作る Proc]
    def self.tramp_parts(bsig, ns)
      cps = ["void* spbCtx"]
      cargs = []
      bsig.params.each_with_index do |t, i|
        case t.kind
        when "int"
          cps.push("long a#{i}")
          cargs.push("a#{i}")
        when "float"
          cps.push("double a#{i}")
          cargs.push("a#{i}")
        when "bool"
          cps.push("byte a#{i}")
          cargs.push("a#{i} != 0")
        when "str"
          cps.push("byte* a#{i}", "nuint a#{i}Len")
          cargs.push("Interop.BlockStr(a#{i}, a#{i}Len)")
        else
          # 借りたハンドルに参照を 1 つ足して包む（外へ持ち出してよい。Dispose で手放す）
          cps.push("void* a#{i}")
          cargs.push("global::#{ns}.#{t.cls}.SpbWrap(Interop.Retained(a#{i}))")
        end
      end
      rk = bsig.ret.kind
      oty = { "int" => "long*", "float" => "double*", "bool" => "byte*", "str" => "SpbBytes*" }[rk]
      cps.push("#{oty} spbOut") unless oty.nil?
      cps.push("SpbError* spbErr")
      [cps, cargs, rk]
    end

    def self.tramp_stmt(rk, callx)
      case rk
      when "void" then "#{callx};"
      when "int", "float" then "*spbOut = #{callx};"
      when "bool" then "*spbOut = #{callx} ? (byte)1 : (byte)0;"
      else "*spbOut = Interop.AllocUtf8(#{callx});"
      end
    end

    # Proc 型の引数。デリゲートを GCHandle に入れて ctx にし、中継のメソッドと、GCHandle を解放するメソッドと一緒に渡す
    # （ネイティブ側が、コアが Proc を手放した後か、Proc を渡せなかったときに解放のメソッドを 1 回呼ぶ）。
    # 中継のメソッド（private static）のコードを返す
    def self.proc_param(e, p, n, ns, sig, pre, late, args)
      del = sig_delegate(p.ty.sig)
      kind = e.role == "cmethod" ? "S" : ""
      tname = "SpbProc" + kind + method_name(e.role == "fn" ? e.meth : e.rmeth) + "_" + Names.camel(p.name)
      x = Names.camel(p.name)
      if p.ty.nullable
        # null なら、関数ポインタ・状態・解放の関数をすべて null にする（Ruby の nil）
        sig.push("#{del}? #{n}")
        late.push("#{sig_fp_type(p.ty.sig)} spbF_#{x} = #{n} is null ? null : &#{tname};",
                  "delegate* unmanaged[Cdecl]<void*, void> spbR_#{x} = #{n} is null ? null : &ProcState.Release;",
                  "void* spbP_#{x} = #{n} is null ? null : ProcState.Alloc(#{n});")
        args.push("spbF_#{x}", "spbP_#{x}", "spbR_#{x}")
      else
        sig.push("#{del} #{n}")
        pre.push("ArgumentNullException.ThrowIfNull(#{n});")
        late.push("void* spbP_#{x} = ProcState.Alloc(#{n});")
        args.push("&#{tname}", "spbP_#{x}", "&ProcState.Release")
      end
      cps, cargs, rk = tramp_parts(p.ty.sig, ns)
      stmt = tramp_stmt(rk, "((#{del})ProcState.Get(spbCtx))(#{cargs.join(", ")})")
      <<CS
        [System.Runtime.InteropServices.UnmanagedCallersOnly(CallConvs = new[] { typeof(System.Runtime.CompilerServices.CallConvCdecl) })]
        private static int #{tname}(#{cps.join(", ")})
        {
            try
            {
                #{stmt}
                return 0;
            }
            catch (Exception spbEx)
            {
                return ProcState.Fail(spbEx, spbErr);
            }
        }

CS
    end

    # ネイティブに渡す関数ポインタの型（C の spb_<lib>_<func>_block と同じ形）
    def self.block_fp_type(e)
      sig_fp_type(e.block)
    end

    def self.sig_fp_type(bsig)
      ps = Generator::Shim.sig_c_params(bsig).map { |d| ffi_param(d).split(" ")[0] }
      "delegate* unmanaged[Cdecl]<#{(ps + ["int"]).join(", ")}>"
    end

    # ブロックの引数。デリゲートを BlockState に入れ（GCHandle で ctx にする）、中継のメソッドの関数ポインタと渡す。
    # 中継のメソッド（private static）のコードを返す
    def self.block_param(lib, e, ns, sig, pre, args)
      n = e.host_params.any? { |p| Names.camel(p.name) == "block" } ? "spbBlock" : "block"
      del = block_delegate(e)
      sig.push("#{del} #{n}")
      pre.push("ArgumentNullException.ThrowIfNull(#{n});", "using var spbBlk = new BlockState(#{n});")
      tname = "SpbBlk" + method_name(e.role == "fn" ? e.meth : e.rmeth)
      args.push("&#{tname}", "spbBlk.Ctx")
      cps, cargs, rk = tramp_parts(e.block, ns)
      stmt = tramp_stmt(rk, "((#{del})spbSt.F)(#{cargs.join(", ")})")
      <<CS
        [System.Runtime.InteropServices.UnmanagedCallersOnly(CallConvs = new[] { typeof(System.Runtime.CompilerServices.CallConvCdecl) })]
        private static int #{tname}(#{cps.join(", ")})
        {
            var spbSt = BlockState.Enter(spbCtx, spbErr);
            if (spbSt is null) return 1;
            try
            {
                #{stmt}
                return 0;
            }
            catch (Exception spbEx)
            {
                return spbSt.Fail(spbEx, spbErr);
            }
            finally
            {
                spbSt.Busy = false;
            }
        }

CS
    end

    def self.proc_state_cs
      <<CS
    /// <summary>Proc 型の引数として渡したデリゲート（コアが保存して後で呼ぶ）。GCHandle で ctx にする</summary>
    internal static unsafe class ProcState
    {
        internal static void* Alloc(Delegate f) => (void*)GCHandle.ToIntPtr(GCHandle.Alloc(f));

        internal static Delegate Get(void* ctx) => (Delegate)GCHandle.FromIntPtr((IntPtr)ctx).Target!;

        /// <summary>コアが Proc を手放した後に、ネイティブ側から 1 回呼ばれる（どのスレッドかは決まっていない）</summary>
        [System.Runtime.InteropServices.UnmanagedCallersOnly(CallConvs = new[] { typeof(System.Runtime.CompilerServices.CallConvCdecl) })]
        internal static void Release(void* ctx) => GCHandle.FromIntPtr((IntPtr)ctx).Free();

        /// <summary>デリゲートが投げた例外を Ruby の例外にする（SpinelException はそのクラス、それ以外は RuntimeError）</summary>
        internal static int Fail(Exception ex, SpbError* err)
        {
            if (ex is SpinelException se) SetErr(err, se.ClassName, se.RubyMessage);
            else SetErr(err, "RuntimeError", ex.GetType().FullName + ": " + ex.Message);
            return 1;
        }

        private static void SetErr(SpbError* err, string cls, string msg)
        {
            err->Cls = Interop.AllocLossy(cls);
            err->Msg = Interop.AllocLossy(msg);
        }
    }

CS
    end

    def self.block_state_cs(lib)
      <<CS
    /// <summary>ブロックとして渡したデリゲートと、その実行の状態（1 回の呼び出しの間だけ使う）</summary>
    internal sealed unsafe class BlockState : IDisposable
    {
        internal readonly Delegate F;
        internal bool Busy;
        private ExceptionDispatchInfo? _thrown;
        private GCHandle _self;

        internal BlockState(Delegate f)
        {
            F = f;
            _self = GCHandle.Alloc(this);
        }

        internal void* Ctx => (void*)GCHandle.ToIntPtr(_self);

        public void Dispose()
        {
            if (_self.IsAllocated) _self.Free();
        }

        /// <summary>中継のメソッドの入口。呼び出し中に同じブロックがもう一度呼ばれたら断る</summary>
        internal static BlockState? Enter(void* ctx, SpbError* err)
        {
            var st = (BlockState)GCHandle.FromIntPtr((IntPtr)ctx).Target!;
            if (st.Busy)
            {
                SetErr(err, "RuntimeError", "spinbind: the block was called again while it was running");
                return null;
            }
            st.Busy = true;
            return st;
        }

        /// <summary>ブロックが投げた例外を Ruby の例外にする（SpinelException はそのクラス、それ以外は RuntimeError）。
        /// 元の例外は覚えておき、呼び出しが失敗したら Done で投げ直す</summary>
        internal int Fail(Exception ex, SpbError* err)
        {
            _thrown ??= ExceptionDispatchInfo.Capture(ex);
            if (ex is SpinelException se) SetErr(err, se.ClassName, se.RubyMessage);
            else SetErr(err, "RuntimeError", ex.GetType().FullName + ": " + ex.Message);
            return 1;
        }

        private static void SetErr(SpbError* err, string cls, string msg)
        {
            err->Cls = Interop.AllocLossy(cls);
            err->Msg = Interop.AllocLossy(msg);
        }

        /// <summary>呼び出しの後始末。失敗していて、ブロックが例外を投げていれば、その例外を投げ直す</summary>
        internal void Done(int rc, SpbError* err)
        {
            if (rc == 0 || _thrown is null) return;
            Native.spb_#{lib}_error_free(err);
            _thrown.Throw();
        }
    }

CS
    end
  end
end
