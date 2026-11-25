# Generates the C# project (.csproj and .g.cs files).
#
# - One static class per Ruby module, methods exposed in PascalCase
#   (`Hoge.find_index` -> `Hoge.FindIndex`, `valid?` -> `IsValid`)
# - raise becomes SpinelException; nilable types become `long?` / `string?` etc.
# - Arguments are copied to unmanaged memory per call (ArgBuffer) and freed afterwards
# - Native libraries (bindings/native/<rid>/) are copied to the referencing app's output directory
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

    # Ruby method name -> C# method name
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

    # Parameter types are wider than return types (accept any list / enumerable)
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
      # Block / Proc function types (spb_<lib>_<func>_block / _proc) become C function pointers
      ct = ctype.end_with?("_block") && !e.nil? ? block_fp_type(e) : C2CS[ctype]
      if ctype.end_with?("_proc") && !e.nil?
        pp = e.own_params.find { |x| x.ty.proc? && x.name == name }
        ct = sig_fp_type(pp.ty.sig) unless pp.nil?
      end
      ct = "delegate* unmanaged[Cdecl]<void*, void>" if ctype == "spb_release_fn"
      raise Error, "internal error: C type `#{ctype}` has no C# equivalent" if ct.nil?
      ct + " " + ident(name)
    end

    def self.generate(config, model)
      dir = File.join(config.out_dir, "csharp")
      Util.mkdir_p(dir)
      # Delete previous output: a stale <name>.g.cs would still be compiled by the SDK's default glob,
      # and a renamed namespace would leave two .csproj files. Only spinbind's own files are removed.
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
        # .NET for iOS / Android is not supported
        next if pf == "ios" || pf == "android"
        if pf == "windows"
          f = "win-x64/#{lib}.dll"
          items += "    <None Include=\"../native/#{f}\" Link=\"#{lib}.dll\" Condition=\"Exists('../native/#{f}') And $([MSBuild]::IsOSPlatform('Windows'))\" CopyToOutputDirectory=\"PreserveNewest\" Visible=\"false\" />\n"
        else
          # Copy only the current OS/arch build (.NET probes lib<lib>.so / lib<lib>.dylib by name)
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

  <!-- Native libraries, copied to the referencing app's output directory -->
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

// Load the native library only from this assembly's directory, so a same-named DLL on PATH or in the
// current directory can't be hijacked in. System32 limits further probing to system dirs (ignored off Windows).
// Applied at assembly level because the attribute can't go on a class.
[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]

namespace #{ns}
{
    /// <summary>An exception raised in Ruby</summary>
    public sealed class SpinelException : Exception
    {
        /// <summary>The Ruby exception class name (e.g. ArgumentError)</summary>
        public string ClassName { get; }

        /// <summary>The Ruby exception message</summary>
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

    /// <summary>A reference to a Ruby object. Once released the object can be GC'd in Ruby (the finalizer releases it if not disposed)</summary>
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

        /// <summary>A string argument passed to a block</summary>
        internal static string BlockStr(byte* p, nuint len) => Decode(p, len, "passed to the block");

        /// <summary>Adds a reference to a borrowed block-argument handle (to be wrapped with SpbWrap)</summary>
        internal static IntPtr Retained(void* h)
        {
            Native.spb_#{lib}_retain(h);
            return (IntPtr)h;
        }

        /// <summary>Writes UTF-8 into spb_#{lib}_alloc memory (the shim copies and frees it). Throws on invalid UTF-16</summary>
        internal static SpbBytes AllocUtf8(string? s)
        {
            if (s is null) throw new InvalidOperationException("spinbind: the block returned null for a String");
            int n = Strict.GetByteCount(s);
            byte* p = (byte*)Native.spb_#{lib}_alloc((nuint)n);
            if (p == null) throw new OutOfMemoryException();
            if (n > 0) fixed (char* c = s) Strict.GetBytes(c, s.Length, p, n);
            return new SpbBytes { Ptr = p, Len = (nuint)n };
        }

        /// <summary>Non-throwing UTF-8 write for a block exception's cls / msg. Empty if allocation fails</summary>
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
            // Enumerable.ToArray copies an ICollection (e.g. Dictionary) in one pass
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

#{model.entries.any? { |e| e.block } ? block_state_cs(lib) : ""}#{model.entries.any? { |e| e.own_params.any? { |p| p.ty.proc? } } ? proc_state_cs : ""}    /// <summary>Unmanaged memory for one call's arguments, freed together on Dispose</summary>
    internal sealed unsafe class ArgBuffer : IDisposable
    {
        private readonly List<IntPtr> _allocs = new List<IntPtr>();
        private readonly List<SafeHandle> _refs = new List<SafeHandle>();

        // Throw on invalid UTF-16 (lone surrogates) instead of substituting U+FFFD,
        // matching the EncodingError raised for invalid UTF-8 return values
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
            // Encode straight into unmanaged memory, without an intermediate byte[]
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
            // All string bytes go into a single allocation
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
                // If an element changed since it was measured, GetBytes throws rather than overrunning
                string s = a![i];
                int l = (int)lens[i];
                if (l > 0) fixed (char* c = s) Strict.GetBytes(c, s.Length, buf, l);
                ptrs[i] = buf;
                buf += l;
            }
            return ptrs;
        }

        /// <summary>Space for n handles</summary>
        public void** Ptrs(int n) => (void**)Alloc((nuint)n * (nuint)sizeof(void*));

        /// <summary>AddRefs h for the duration of the call and returns its handle (released on Dispose)</summary>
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

    # Wrapper classes for Procs returned by methods. Each holds an id into the facade's Proc table;
    # Invoke calls it, Dispose (or the finalizer) releases it.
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
    /// <summary>The Proc returned by <c>#{e.ruby_name}</c> (<c>#{rbs}</c>). Call it with <see cref="Invoke"/>; Dispose releases it to the core's GC</summary>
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
    /// <summary>The Ruby <c>#{mod}</c> module</summary>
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
      # Method names available on this class (including inherited), to detect clashes with Async variants
      taken = ([cls] + model.ancestors(cls)).map { |c| model.members(c).select { |x| x.role == "method" || x.role == "cmethod" }.map { |x| method_name(x.rmeth) } }.flatten
      # Methods already on an exposed ancestor are inherited (Ruby dispatches to the subclass)
      model.members(cls).each do |e|
        next if e.role == "method" && model.inherited_member?(cls, e.rmeth)
        # Class methods shadowing an ancestor's use `new`: they must call Ruby on the subclass, so inheriting won't do
        hide = e.role == "cmethod" && model.ancestors(cls).any? { |a| model.members(a).any? { |x| x.role == "cmethod" && x.rmeth == e.rmeth } }
        body += method_cs(lib, e, config.csharp_namespace, hide, taken)
      end
      parent = model.parent(cls)
      sealed = model.subclasses?(cls) ? "" : "sealed "
      # Wrap returned handles as their actual class (nearest exposed class)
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
    /// <summary>A reference to an instance of the Ruby <c>#{cls}</c> class (subclass of <c>#{parent}</c>). Dispose when done</summary>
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
    /// <summary>A reference to an instance of the Ruby <c>#{cls}</c> class. Dispose when done</summary>
    public #{sealed}unsafe class #{cls} : IDisposable
    {
        internal readonly SpbHandle Spb;

        internal #{cls}(SpbHandle h) { Spb = h; }

#{wrap}
        /// <summary>Releases the reference. The Ruby object becomes collectable once the last reference is released</summary>
        public void Dispose() => Spb.Dispose();

        /// <summary>Whether both refer to the same Ruby object (Ruby's <c>equal?</c>)</summary>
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

    # ns is the C# namespace. Wrapper classes are written with global:: because a module method named like
    # a class (e.g. Zoo.Dog) would make `Dog.SpbWrap` resolve Dog as the method.
    # taken: method names on the same type (and ancestors); if <Name>Async is taken, skip the async variant with a warning.
    def self.method_cs(lib, e, ns, hide = false, taken = [])
      sig = []
      pre = []
      args = []
      refs = []   # SafeHandles to DangerousAddRef during the call ([expr, nullable])
      needs_buf = false
      procs_cs = ""   # trampolines for Proc parameters
      late = []       # statements right before the native call (Proc GCHandles, so a failed argument check can't leak them)
      if e.role == "method"
        refs.push(["Spb", false])
        args.push("(void*)Spb.DangerousGetHandle()")
      end
      # id of the returned Proc (ObjectDisposedException if disposed)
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
        # Reject null for non-nullable reference types before reaching Ruby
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
          # Value SafeHandles are AddRef'd for the call (released by spbArgs.Dispose)
          pre.push("var kv_#{x} = Interop.Pairs(#{n});",
                   "long* pk_#{x} = spbArgs.Longs(Interop.Keys(kv_#{x}), out nuint n_#{x});",
                   "void** pv_#{x} = spbArgs.Ptrs(kv_#{x}.Length);",
                   "for (int i = 0; i < kv_#{x}.Length; i++) pv_#{x}[i] = spbArgs.Ref((kv_#{x}[i].Value ?? throw new ArgumentNullException(nameof(#{n}), \"null value\")).Spb);")
          args.push("pk_#{x}", "pv_#{x}", "n_#{x}")
        when "str_obj_hash"
          # Value SafeHandles are AddRef'd for the call (released by spbArgs.Dispose)
          pre.push("var kv_#{x} = Interop.Pairs(#{n});",
                   "byte** pk_#{x} = spbArgs.Strings(Interop.Keys(kv_#{x}), out nuint* lk_#{x}, out nuint n_#{x});",
                   "void** pv_#{x} = spbArgs.Ptrs(kv_#{x}.Length);",
                   "for (int i = 0; i < kv_#{x}.Length; i++) pv_#{x}[i] = spbArgs.Ref((kv_#{x}[i].Value ?? throw new ArgumentNullException(nameof(#{n}), \"null value\")).Spb);")
          args.push("pk_#{x}", "lk_#{x}", "pv_#{x}", "n_#{x}")
        when "obj_array"
          # Element SafeHandles are AddRef'd for the call (released by spbArgs.Dispose)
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
        # Wrap the returned Proc id (0 for nil) in a disposable class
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
        # The returned handle already owns one reference; wrap it directly
        outs.push("void* spbOut = null;")
        args.push("&spbOut")
        ret.push("if (spbOut == null) return null;") if r.nullable
        ret.push(e.role == "ctor" ? "return (IntPtr)spbOut;" : "return global::#{ns}.#{r.cls}.SpbWrap((IntPtr)spbOut);")
      when "str"
        outs.push("SpbBytes spbOut = default;")
        args.push("&spbOut")
        ret.push("return Interop.TakeString(spbOut);")
      when "int_obj_hash"
        # Integer keys can't fail to convert; values are wrapped as their actual class
        outs.push("SpbList spbOutKeys = default;", "SpbList spbOutVals = default;")
        args.push("&spbOutKeys", "&spbOutVals")
        ret.push("var spbHs = Interop.TakeHandles(spbOutVals);",
                 "var spbObjs = new #{r.cls}[spbHs.Length];",
                 "for (int i = 0; i < spbHs.Length; i++) spbObjs[i] = global::#{ns}.#{r.cls}.SpbWrap(spbHs[i]);",
                 "return Interop.ToDict(Interop.TakeLongs(spbOutKeys), spbObjs);")
      when "str_obj_hash"
        # Wrap value handles first so they can be disposed if key decoding throws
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
        # Each returned handle already owns one reference; wrap them directly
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
        # Free the values buffer if key decoding (UTF-8 validation) throws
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
        # Keep handles alive even if another thread disposes them mid-call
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
        # spbRef being true implies non-null; `!` silences the nullable warning
        refs.each_with_index { |rf, i| lines.push("    if (spbRef#{i}) #{rf[1] ? rf[0].sub(".Spb", "!.Spb") : rf[0]}.DangerousRelease();") }
        lines.push("}")
      end
      bdoc = e.block ? " { (#{e.block.params.map { |t| t.rbs }.join(", ")}) -> #{e.block.ret.rbs} }" : ""
      rbs = "(#{e.host_params.map { |p| p.ty.rbs }.join(", ")})#{bdoc} -> #{r.rbs}"
      rtype = r.void? ? "void" : (r.proc? ? Names.proc_struct(e) + (r.nullable ? "?" : "") : cs_type(r))
      doc = "        /// <summary><c>#{e.ruby_name}</c>: <c>#{rbs.gsub("<", "&lt;").gsub(">", "&gt;")}</c></summary>\n"
      if e.block
        doc += "        /// <remarks>The block runs during this call, on the calling thread. An exception it throws becomes a Ruby exception,\n" \
               "        /// and if the call then fails, the block's original exception is rethrown</remarks>\n"
      end
      if e.host_params.any? { |x| x.ty.proc? }
        doc += "        /// <remarks>Proc-typed delegates are stored by the core and called later: on the calling thread if invoked\n" \
               "        /// during a host call, or on the core Thread that invokes them. Exceptions become Ruby exceptions.\n" \
               "        /// The delegate is released once the core drops the Proc (is GC'd)</remarks>\n"
      end
      doc += "        /// <exception cref=\"SpinelException\">When Ruby raises an exception</exception>\n"
      body = lines.map { |l| "            " + l }.join("\n")
      if e.role == "ctor"
        # Constructor: a static method creates the handle and the public constructor wraps it
        names = e.host_params.map { |p| ident(Names.camel(p.name)) }
        return doc + "        public #{e.cls}(#{sig.join(", ")}) : this(new SpbHandle(SpbNew(#{names.join(", ")}))) { }\n\n" \
               "        private static IntPtr SpbNew(#{sig.join(", ")})\n        {\n#{body}\n        }\n\n" + procs_cs
      end
      mod = e.role == "method" || e.role == "proc_call" ? "public" : (hide ? "public static new" : "public static")
      name = method_name(e.role == "fn" ? e.meth : e.rmeth)
      name = "Invoke" if e.role == "proc_call"
      out = doc + "        #{mod} #{rtype} #{name}(#{sig.join(", ")})\n        {\n#{body}\n        }\n\n" + (bl.nil? ? "" : bl) + procs_cs
      # XxxAsync runs the sync method on the thread pool. Skipped for Proc invocation and for block-taking
      # methods (blocks are promised to run on the calling thread).
      return out if e.role == "proc_call" || e.block
      if taken.include?(name + "Async")
        $stderr.puts "spinbind: warning: not generating the C# async variant #{name}Async of #{e.ruby_name}; a method with that name already exists"
        return out
      end
      task = "global::System.Threading.Tasks.Task"
      names = e.host_params.map { |p| ident(Names.camel(p.name)) }
      out + "        /// <summary>Async version of <c>#{e.ruby_name}</c> (runs <see cref=\"#{name}\"/> on the thread pool)</summary>\n" \
            "        #{mod} #{rtype == "void" ? task : "#{task}<#{rtype}>"} #{name}Async(#{sig.join(", ")}) => #{task}.Run(() => #{name}(#{names.join(", ")}));\n\n"
    end

    # ---- Blocks ----

    def self.block_arg_type(t)
      { "int" => "long", "float" => "double", "bool" => "bool", "str" => "string" }[t.kind] || t.cls
    end

    # Block delegate type (Action<...> / Func<..., R>)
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

    # Trampoline parts: [C params, delegate args, return kind]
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
          # AddRef the borrowed handle so the wrapper may escape the block (released on Dispose)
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

    # Proc parameter: the delegate goes into a GCHandle used as ctx, passed with a trampoline and a release
    # function (native calls release once, after the core drops the Proc or if passing it failed).
    # Returns the trampoline's (private static) code.
    def self.proc_param(e, p, n, ns, sig, pre, late, args)
      del = sig_delegate(p.ty.sig)
      kind = e.role == "cmethod" ? "S" : ""
      tname = "SpbProc" + kind + method_name(e.role == "fn" ? e.meth : e.rmeth) + "_" + Names.camel(p.name)
      x = Names.camel(p.name)
      if p.ty.nullable
        # null (Ruby nil): function pointer, state and release function are all null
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

    # Function pointer type passed to native code (same shape as C's spb_<lib>_<func>_block)
    def self.block_fp_type(e)
      sig_fp_type(e.block)
    end

    def self.sig_fp_type(bsig)
      ps = Generator::Shim.sig_c_params(bsig).map { |d| ffi_param(d).split(" ")[0] }
      "delegate* unmanaged[Cdecl]<#{(ps + ["int"]).join(", ")}>"
    end

    # Block parameter: the delegate goes into a BlockState (GCHandle as ctx), passed with the trampoline pointer.
    # Returns the trampoline's (private static) code.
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
    /// <summary>Delegates passed as Proc arguments (stored by the core and called later), held via GCHandle as ctx</summary>
    internal static unsafe class ProcState
    {
        internal static void* Alloc(Delegate f) => (void*)GCHandle.ToIntPtr(GCHandle.Alloc(f));

        internal static Delegate Get(void* ctx) => (Delegate)GCHandle.FromIntPtr((IntPtr)ctx).Target!;

        /// <summary>Called once from native code after the core drops the Proc (on an arbitrary thread)</summary>
        [System.Runtime.InteropServices.UnmanagedCallersOnly(CallConvs = new[] { typeof(System.Runtime.CompilerServices.CallConvCdecl) })]
        internal static void Release(void* ctx) => GCHandle.FromIntPtr((IntPtr)ctx).Free();

        /// <summary>Converts the delegate's exception to a Ruby one (SpinelException keeps its class, others become RuntimeError)</summary>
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
    /// <summary>A delegate passed as a block and its execution state (lives for a single call)</summary>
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

        /// <summary>Trampoline entry. Rejects reentrant calls to the same block</summary>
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

        /// <summary>Converts the block's exception to a Ruby one (SpinelException keeps its class, others become RuntimeError).
        /// The original is kept and rethrown by Done if the call fails</summary>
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

        /// <summary>Post-call cleanup: if the call failed and the block threw, rethrow that exception</summary>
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
