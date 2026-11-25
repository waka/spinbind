# Generates the Swift package (SwiftPM).
#
# - Package.swift, a module map for the C header (Sources/C<Module>/) and the safe API (Sources/<Module>/)
# - Ruby modules become enums with static funcs; raise becomes throws (SpinelError); nilable becomes Optional
# - Argument labels are the Ruby parameter names in camelCase. Integer maps to Int (64-bit targets only)
# - The native library is linked statically (bindings/native/<rid>/lib<lib>.a)
module Spinbind
  module Generator::Swift
    KEYWORDS = ["associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func", "import", "init",
                "inout", "internal", "let", "open", "operator", "private", "precedencegroup", "protocol", "public",
                "rethrows", "static", "struct", "subscript", "typealias", "var", "break", "case", "catch", "continue",
                "default", "defer", "do", "else", "fallthrough", "for", "guard", "if", "in", "repeat", "return",
                "throw", "switch", "where", "while", "Any", "as", "await", "false", "is", "nil", "self", "Self",
                "super", "throws", "true", "try", "async", "some", "any", "consume", "copy", "borrowing", "consuming"]

    # Escape keywords with backticks
    def self.ident(name)
      KEYWORDS.include?(name) ? "`" + name + "`" : name
    end

    # Ruby method name -> Swift function name (valid? -> isValid, save! -> saveBang)
    def self.func_name(meth)
      return ident("is" + Names.pascal(meth[0, meth.length - 1])) if meth.end_with?("?")
      return ident(Names.camel(meth[0, meth.length - 1]) + "Bang") if meth.end_with?("!")
      ident(Names.camel(meth))
    end

    def self.module_name(config)
      config.swift_module
    end

    # Swift type for parameters and return values
    def self.sw_type(t)
      base = case t.kind
             when "int" then "Int"
             when "float" then "Double"
             when "bool" then "Bool"
             when "str" then "String"
             when "int_array" then "[Int]"
             when "float_array" then "[Double]"
             when "str_array" then "[String]"
             when "str_int_hash" then "[String: Int]"
             when "str_str_hash" then "[String: String]"
             when "int_int_hash" then "[Int: Int]"
             when "int_str_hash" then "[Int: String]"
             when "obj" then t.cls
             when "obj_array" then "[#{t.cls}]"
             when "str_obj_hash" then "[String: #{t.cls}]"
             when "int_obj_hash" then "[Int: #{t.cls}]"
             when "proc" then "(#{proc_fn_type(t.sig, true)})"
             else raise Error, "Swift does not support type `#{t.rbs}` yet"
             end
      t.nullable ? base + "?" : base
    end

    # Swift type of a block / Proc argument
    def self.block_arg_type(t)
      { "int" => "Int", "float" => "Double", "bool" => "Bool", "str" => "String" }[t.kind] || t.cls
    end

    def self.block_ret_type(t)
      t.kind == "void" ? "Void" : block_arg_type(t)
    end

    # Closure type. sendable for Procs, which may later be called from any thread
    def self.proc_fn_type(bsig, sendable)
      (sendable ? "@Sendable " : "") + "(#{bsig.params.map { |t| block_arg_type(t) }.join(", ")}) throws -> #{block_ret_type(bsig.ret)}"
    end

    # @convention(c) trampoline closure. state is the type behind ctx (SpbBlockState for blocks, SpbProcBox for Procs),
    # run is its method to invoke. C parameter names match Generator::Shim.sig_c_params.
    def self.tramp_closure(bsig, state, run)
      names = Generator::Shim.sig_c_params(bsig).map { |d| Generator::Shim.param_name(d) }
      cargs = []
      bsig.params.each_with_index do |t, i|
        cargs.push(case t.kind
                   when "int" then "Int(a#{i})"
                   when "float" then "a#{i}"
                   when "bool" then "a#{i} != 0"
                   when "str" then "try spbDecode(a#{i}, a#{i}_len, \"passed to the block\")"
                   # AddRef the borrowed handle so the wrapper may escape the closure
                   else "spbWrap#{t.cls}(spbRetained(a#{i}!))"
                   end)
      end
      put = case bsig.ret.kind
            when "void" then "{ _ in }"
            when "int" then "{ out!.pointee = Int64($0) }"
            when "float" then "{ out!.pointee = $0 }"
            when "bool" then "{ out!.pointee = $0 ? 1 : 0 }"
            else "{ out!.pointee = spbAllocBytes($0) }"
            end
      "{ #{names.join(", ")} in Unmanaged<#{state}>.fromOpaque(ctx!).takeUnretainedValue().#{run}(err, { f in try f(#{cargs.join(", ")}) }, #{put}) }"
    end

    # Output goes to bindings/swift/<Module>/: SwiftPM identifies packages by directory name, so placing it
    # directly in bindings/swift/ would clash with an app directory also named swift.
    def self.generate(config, model, info)
      mod = module_name(config)
      dir = File.join(config.out_dir, "swift", mod)
      cmod = "C" + mod
      csrc = File.join(dir, "Sources", cmod)
      src = File.join(dir, "Sources", mod)
      Util.mkdir_p(csrc)
      Util.mkdir_p(src)
      # Delete previous .swift output so files for removed modules aren't compiled
      Dir.children(src).each do |f|
        path = File.join(src, f)
        File.delete(path) if File.file?(path) && f.end_with?(".swift")
      end
      lib = config.lib_name
      File.write(File.join(dir, "Package.swift"), package_swift(config, info))
      File.write(File.join(csrc, lib + ".h"), Generator::Shim.header(lib, model))
      File.write(File.join(csrc, "module.modulemap"),
                 "// Generated by spinbind. Do not edit.\nmodule #{cmod} [system] {\n  header \"#{lib}.h\"\n  export *\n}\n")
      File.write(File.join(src, "Runtime.swift"), runtime_swift(config))
      xcframework(config, model, dir, info)
      mods = []
      model.functions.each { |e| mods.push(e.mod) unless mods.include?(e.mod) }
      mods.each do |m|
        File.write(File.join(src, m + ".swift"), module_swift(config, model, m, model.functions.select { |e| e.mod == m }))
      end
      model.classes.each do |c|
        File.write(File.join(src, c + ".swift"), class_swift(config, model, c))
      end
      procs = model.entries.select { |e| e.ret.proc? }
      File.write(File.join(src, "Procs.swift"), procs_swift(config, model, procs)) unless procs.empty?
      dir
    end

    # Package.swift. Uses the xcframework as a binaryTarget when present (macOS / iOS); otherwise links the static
    # library from ../../native/<rid>/. That path needs unsafeFlags, so apps must depend on it via .package(path:).
    def self.package_swift(config, info)
      mod = module_name(config)
      lib = config.lib_name
      # spinbind builds the iOS library with this minimum version
      platforms = config.platforms.include?("ios") ? "\n    platforms: [.iOS(\"#{Platform::Ios::MIN_VERSION}\")]," : ""
      <<SW
// swift-tools-version:5.9
// Generated by spinbind. Do not edit.
import PackageDescription
import Foundation

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

// On macOS / iOS, use C#{mod}.xcframework (built by spinbind on macOS) if present. The manifest is evaluated
// on macOS even for iOS builds, so iOS requires the xcframework (the rid static library below won't work).
// As a binaryTarget it needs no unsafeFlags, so it works via a git URL dependency or from an Xcode project.
// System libraries required by the static library are read from C#{mod}.libs next to it.
#if os(macOS)
let useXCFramework = FileManager.default.fileExists(atPath: here.appendingPathComponent("C#{mod}.xcframework").path)
#else
let useXCFramework = false
#endif

// Otherwise (Linux, or macOS without the xcframework) link bindings/native/<rid>/lib#{lib}.a statically,
// relative to this file. System libraries are read from #{lib}.libs in the same directory.
let native = here.appendingPathComponent("../../native").standardized.path
#if os(Linux) && arch(x86_64)
let rid = "linux-x64"
#elseif os(Linux) && arch(arm64)
let rid = "linux-arm64"
#elseif os(macOS) && arch(arm64)
let rid = "osx-arm64"
#elseif os(macOS) && arch(x86_64)
let rid = "osx-x64"
#else
let rid = "unsupported"
#endif

// Extract only -l<name> and -framework <name> from <lib>.libs. Anything else is dropped: the values come from
// dependencies' ffi_lib, so arbitrary linker flags must not get through.
func readLibs(_ path: String) -> (libs: [String], frameworks: [String]) {
    let ws = ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init)
    var libs: [String] = [], frameworks: [String] = []
    var i = 0
    while i < ws.count {
        if ws[i].hasPrefix("-l") && ws[i].count > 2 {
            libs.append(String(ws[i].dropFirst(2)))
        } else if ws[i] == "-framework" && i + 1 < ws.count {
            frameworks.append(ws[i + 1])
            i += 1
        }
        i += 1
    }
    return (libs, frameworks)
}

let cTarget: Target = useXCFramework
    ? .binaryTarget(name: "C#{mod}", path: "C#{mod}.xcframework")
    : .systemLibrary(name: "C#{mod}", path: "Sources/C#{mod}")
let sys = readLibs(useXCFramework ? here.appendingPathComponent("C#{mod}.libs").path : native + "/" + rid + "/#{lib}.libs")
let linker: [LinkerSetting] = sys.libs.map { .linkedLibrary($0) } + sys.frameworks.map { .linkedFramework($0) } +
    (useXCFramework ? [] : [.unsafeFlags([native + "/" + rid + "/lib#{lib}.a"])])

let package = Package(
    name: "#{mod}",#{platforms}
    products: [.library(name: "#{mod}", targets: ["#{mod}"])],
    targets: [
        cTarget,
        .target(name: "#{mod}", dependencies: ["C#{mod}"], linkerSettings: linker),
    ]
)
SW
    end

    # On macOS, builds C<Module>.xcframework (with header and module map) from whichever static libraries exist:
    # macOS (osx-arm64 + osx-x64 merged with lipo), iOS device (ios-arm64), iOS simulator (iossimulator-arm64).
    # Warns and skips if xcodebuild is missing (e.g. Command Line Tools only).
    def self.xcframework(config, model, dir, info)
      return unless Util.host_os(config.build_dir) == "macos"
      lib = config.lib_name
      mod = module_name(config)
      native = File.join(config.out_dir, "native")
      file = "lib" + lib + ".a"
      macs = ["osx-arm64", "osx-x64"].map { |r| File.join(native, r, file) }.select { |f| File.exist?(f) }
      ios = ["ios-arm64", "iossimulator-arm64"].map { |r| File.join(native, r, file) }.select { |f| File.exist?(f) }
      return if macs.empty? && ios.empty?
      if Util.which("xcodebuild") == ""
        $stderr.puts "spinbind: warning: xcodebuild not found; skipping C#{mod}.xcframework (install Xcode to build it)"
        return
      end
      stage = File.join(config.build_dir, "xcframework")
      hdrs = File.join(stage, "Headers")
      Util.run("rm -rf " + Util.shq(stage), true)
      Util.mkdir_p(hdrs)
      File.write(File.join(hdrs, lib + ".h"), Generator::Shim.header(lib, model))
      File.write(File.join(hdrs, "module.modulemap"),
                 "// Generated by spinbind. Do not edit.\nmodule C#{mod} {\n  header \"#{lib}.h\"\n  export *\n}\n")
      libs = ios.dup
      if macs.length > 1
        a = File.join(stage, file)
        raise Error, "failed to combine the static libraries with lipo" unless Util.run("lipo -create " + macs.map { |l| Util.shq(l) }.join(" ") + " -output " + Util.shq(a), true)
        libs.unshift(a)
      elsif macs.length == 1
        libs.unshift(macs[0])
      end
      out = File.join(dir, "C" + mod + ".xcframework")
      Util.run("rm -rf " + Util.shq(out), true)
      cmd = "xcodebuild -create-xcframework " + libs.map { |l| "-library " + Util.shq(l) + " -headers " + Util.shq(hdrs) }.join(" ") +
            " -output " + Util.shq(out) + " > /dev/null"
      raise Error, "failed to create C#{mod}.xcframework (xcodebuild -create-xcframework)" unless Util.run(cmd, true)
      File.write(File.join(dir, "C" + mod + ".libs"), info.libs.join("\n") + "\n")
      puts "spinbind: " + out
    end

    def self.runtime_swift(config)
      lib = config.lib_name
      cmod = "C" + module_name(config)
      <<SW
// Generated by spinbind. Do not edit.
import #{cmod}
import Dispatch

/// Runs a synchronous call on a background thread and awaits it (used by the async variants)
@available(macOS 10.15, iOS 13.0, *)
func spbAsync<T: Sendable>(_ f: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
        DispatchQueue.global().async { c.resume(with: Result { try f() }) }
    }
}

/// An exception raised in Ruby
public struct SpinelError: Error, CustomStringConvertible, Sendable, Equatable {
    /// The Ruby exception class name (e.g. ArgumentError)
    public let className: String
    /// The exception message
    public let message: String

    public init(className: String, message: String) {
        self.className = className
        self.message = message
    }

    public var description: String { className + ": " + message }
}

/// Memory for one call's arguments, freed together by free() (callers defer it)
final class SpbArgs {
    private var allocs: [UnsafeMutableRawPointer] = []

    private func alloc<T>(_ n: Int, _ t: T.Type) -> UnsafeMutablePointer<T> {
        let p = UnsafeMutableRawPointer.allocate(byteCount: max(n, 1) * MemoryLayout<T>.stride, alignment: MemoryLayout<T>.alignment)
        allocs.append(p)
        return p.bindMemory(to: T.self, capacity: max(n, 1))
    }

    func free() {
        for p in allocs { p.deallocate() }
        allocs.removeAll()
    }

    func bytes(_ s: String) -> (UnsafePointer<UInt8>, Int) {
        let u = Array(s.utf8)
        let p = alloc(u.count, UInt8.self)
        for i in 0..<u.count { p[i] = u[i] }
        return (UnsafePointer(p), u.count)
    }

    func ints(_ xs: [Int]) -> (UnsafePointer<Int64>, Int) {
        let p = alloc(xs.count, Int64.self)
        for i in 0..<xs.count { p[i] = Int64(xs[i]) }
        return (UnsafePointer(p), xs.count)
    }

    func doubles(_ xs: [Double]) -> (UnsafePointer<Double>, Int) {
        let p = alloc(xs.count, Double.self)
        for i in 0..<xs.count { p[i] = xs[i] }
        return (UnsafePointer(p), xs.count)
    }

    func strings(_ xs: [String]) -> (UnsafePointer<UnsafePointer<UInt8>?>, UnsafePointer<Int>, Int) {
        let ptrs = alloc(xs.count, UnsafePointer<UInt8>?.self)
        let lens = alloc(xs.count, Int.self)
        for i in 0..<xs.count {
            let (p, n) = bytes(xs[i])
            ptrs[i] = p
            lens[i] = n
        }
        return (UnsafePointer(ptrs), UnsafePointer(lens), xs.count)
    }

    func handles(_ xs: [UnsafeMutableRawPointer]) -> (UnsafePointer<UnsafeMutableRawPointer?>, Int) {
        let p = alloc(xs.count, UnsafeMutableRawPointer?.self)
        for i in 0..<xs.count { p[i] = xs[i] }
        return (UnsafePointer(p), xs.count)
    }
}

/// AddRefs a borrowed handle (released by the wrapping object's deinit)
func spbRetained(_ h: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer {
    spb_#{lib}_retain(h)
    return h
}

/// Writes UTF-8 into spb_#{lib}_alloc memory (native code copies and frees it)
func spbAllocBytes(_ s: String) -> spb_bytes {
    let u = Array(s.utf8)
    guard let p = spb_#{lib}_alloc(u.count)?.assumingMemoryBound(to: UInt8.self) else { return spb_bytes() }
    for i in 0..<u.count { p[i] = u[i] }
    return spb_bytes(ptr: p, len: u.count)
}

private func spbSetErr(_ err: UnsafeMutablePointer<spb_error>?, _ cls: String, _ msg: String) {
    guard let err = err else { return }
    err.pointee.cls = spbAllocBytes(cls)
    err.pointee.msg = spbAllocBytes(msg)
}

/// Converts a thrown error to a Ruby exception class and message (SpinelError keeps its class, others become RuntimeError)
private func spbSetThrown(_ err: UnsafeMutablePointer<spb_error>?, _ error: Error) {
    if let e = error as? SpinelError {
        spbSetErr(err, e.className, e.message)
    } else {
        spbSetErr(err, "RuntimeError", String(reflecting: type(of: error)) + ": " + String(describing: error))
    }
}

/// A closure passed as a block and its execution state (lives for a single call)
final class SpbBlockState<F> {
    let f: F
    private var busy = false
    private var thrown: Error?

    init(_ f: F) { self.f = f }

    /// Called from the trampoline. Writes the result via put, or converts a thrown error (0 = ok, 1 = exception)
    func run<T>(_ err: UnsafeMutablePointer<spb_error>?, _ call: (F) throws -> T, _ put: (T) -> Void) -> Int32 {
        if busy {
            spbSetErr(err, "RuntimeError", "spinbind: the block was called again while it was running")
            return 1
        }
        busy = true
        defer { busy = false }
        do {
            put(try call(f))
            return 0
        } catch {
            if thrown == nil { thrown = error }
            spbSetThrown(err, error)
            return 1
        }
    }

    /// Post-call cleanup: if the call failed and the closure threw, rethrow the original error
    func done(_ rc: Int32, _ err: inout spb_error) throws {
        if rc != 0, let t = thrown {
            spb_#{lib}_error_free(&err)
            throw t
        }
        try spbCheck(rc, &err)
    }
}

/// A closure passed as a Proc (stored by the core, called later). Kept alive until native code releases it
final class SpbProcBox<F>: @unchecked Sendable {
    let f: F

    init(_ f: F) { self.f = f }

    /// Called from the trampoline (possibly from any thread, concurrently)
    func run<T>(_ err: UnsafeMutablePointer<spb_error>?, _ call: (F) throws -> T, _ put: (T) -> Void) -> Int32 {
        do {
            put(try call(f))
            return 0
        } catch {
            spbSetThrown(err, error)
            return 1
        }
    }
}

/// Returned handles, each owning one reference (the caller wraps them)
func spbTakeHandles(_ l: spb_list) -> [UnsafeMutableRawPointer] {
    defer { spb_#{lib}_free(l.ptr) }
    guard let p = l.ptr?.assumingMemoryBound(to: UnsafeMutableRawPointer?.self) else { return [] }
    return (0..<l.len).map { p[$0]! }
}

func spbCheck(_ rc: Int32, _ err: inout spb_error) throws {
    if rc == 0 { return }
    let cls = spbLossy(err.cls)
    let msg = spbLossy(err.msg)
    spb_#{lib}_error_free(&err)
    throw SpinelError(className: cls, message: msg)
}

private func spbBuffer(_ p: UnsafePointer<UInt8>?, _ n: Int) -> UnsafeBufferPointer<UInt8> {
    guard let p = p, n > 0 else { return UnsafeBufferPointer(start: nil, count: 0) }
    return UnsafeBufferPointer(start: p, count: n)
}

func spbLossy(_ b: spb_bytes) -> String {
    String(decoding: spbBuffer(b.ptr, b.len), as: UTF8.self)
}

/// Throws EncodingError on invalid UTF-8 instead of substituting
func spbDecode(_ p: UnsafePointer<UInt8>?, _ n: Int, _ what: String = "returned from Ruby") throws -> String {
    let buf = spbBuffer(p, n)
    let s = String(decoding: buf, as: UTF8.self)
    if !s.utf8.elementsEqual(buf) {
        throw SpinelError(className: "EncodingError", message: "spinbind: string " + what + " is not valid UTF-8")
    }
    return s
}

func spbTakeString(_ b: spb_bytes) throws -> String {
    defer { spb_#{lib}_free(b.ptr) }
    return try spbDecode(b.ptr, b.len)
}

func spbTakeInts(_ l: spb_list) -> [Int] {
    defer { spb_#{lib}_free(l.ptr) }
    guard let p = l.ptr?.assumingMemoryBound(to: Int64.self) else { return [] }
    return (0..<l.len).map { Int(p[$0]) }
}

func spbTakeDoubles(_ l: spb_list) -> [Double] {
    defer { spb_#{lib}_free(l.ptr) }
    guard let p = l.ptr?.assumingMemoryBound(to: Double.self) else { return [] }
    return (0..<l.len).map { p[$0] }
}

func spbTakeStrings(_ l: spb_list) throws -> [String] {
    defer { spb_#{lib}_free(l.ptr) }
    guard let t = l.ptr?.assumingMemoryBound(to: spb_bytes.self) else { return [] }
    var out: [String] = []
    out.reserveCapacity(l.len)
    for i in 0..<l.len { out.append(try spbDecode(t[i].ptr, t[i].len)) }
    return out
}

func spbDict<K: Hashable, V>(_ keys: [K], _ vals: [V]) -> [K: V] {
    var d: [K: V] = [:]
    d.reserveCapacity(keys.count)
    for i in 0..<min(keys.count, vals.count) { d[keys[i]] = vals[i] }
    return d
}
SW
    end

    def self.module_swift(config, model, mod, entries)
      body = entries.map { |e| func_swift(config.lib_name, model, e) }.join("\n")
      <<SW
// Generated by spinbind. Do not edit.
import C#{module_name(config)}

/// The Ruby `#{mod}` module
public enum #{mod} {
#{body.chomp}
}
SW
    end

    # Exposed class. The root class owns the handle and releases it in deinit; Ruby inheritance maps to Swift's.
    # Each class has its own labelled designated init (init(spb<Cls>:)); declaring one stops parent initializers
    # from being inherited, so a subclass can't call the parent's new (which would create a parent instance).
    def self.class_swift(config, model, cls)
      lib = config.lib_name
      parent = model.parent(cls)
      body = ""
      model.members(cls).each do |e|
        # Instance methods already on an exposed ancestor are inherited (Ruby dispatches to the subclass)
        next if e.role == "method" && model.inherited_member?(cls, e.rmeth)
        body += "\n" + func_swift(lib, model, e)
      end
      final = model.subclasses?(cls) ? "" : "final "
      # Wrap returned handles as their actual class (nearest exposed class)
      kids = model.self_and_descendants(cls).select { |c| c != cls }
      wrap = if kids.empty?
               "func spbWrap#{cls}(_ h: UnsafeMutableRawPointer) -> #{cls} { #{cls}(spb#{cls}: h) }\n"
             else
               cases = kids.map { |k| "    case #{model.class_index(k)}: return #{k}(spb#{k}: h)\n" }.join
               "func spbWrap#{cls}(_ h: UnsafeMutableRawPointer) -> #{cls} {\n    switch spb_#{lib}_class_of(h) {\n#{cases}" \
                 "    default: return #{cls}(spb#{cls}: h)\n    }\n}\n"
             end
      head = if parent == ""
               <<SW
/// A reference to an instance of the Ruby `#{cls}` class. The object becomes collectable in Ruby when the last reference goes away
public #{final}class #{cls}: @unchecked Sendable {
    let spbHandle: UnsafeMutableRawPointer

    init(spb#{cls} h: UnsafeMutableRawPointer) { spbHandle = h }

    deinit { spb_#{lib}_release(spbHandle) }

    /// Whether both refer to the same Ruby object (Ruby's `equal?`)
    public func sameObject(_ other: #{cls}) -> Bool { spbHandle == other.spbHandle }
SW
             else
               <<SW
/// A reference to an instance of the Ruby `#{cls}` class (subclass of `#{parent}`)
public #{final}class #{cls}: #{parent}, @unchecked Sendable {
    init(spb#{cls} h: UnsafeMutableRawPointer) { super.init(spb#{parent}: h) }
SW
             end
      <<SW
// Generated by spinbind. Do not edit.
import C#{module_name(config)}

#{head}#{body}}

#{wrap}
SW
    end

    # Wrapper classes for Procs returned by methods. Each holds an id into the facade's Proc table;
    # callAsFunction calls it, deinit releases it.
    def self.procs_swift(config, model, entries)
      lib = config.lib_name
      body = ""
      entries.each do |e|
        name = Names.proc_struct(e)
        c = model.proc_fn(e, "proc_call")
        d = model.proc_fn(e, "proc_drop")
        t = e.ret
        rbs = t.nullable ? t.rbs[1, t.rbs.length - 3] : t.rbs
        body += <<SW

/// The Proc returned by `#{e.ruby_name}` (`#{rbs}`). Call it like a function (`callAsFunction`); released to the core's GC when the last reference goes away
public final class #{name}: @unchecked Sendable {
    let spbId: Int64

    init(spbId: Int64) { self.spbId = spbId }

    deinit {
        var spbErr = spb_error()
        if #{Names.shim_func(lib, d)}(spbId, &spbErr) != 0 { spb_#{lib}_error_free(&spbErr) }
    }

#{func_swift(lib, model, c)}}
SW
      end
      "// Generated by spinbind. Do not edit.\nimport C#{module_name(config)}\n" + body
    end

    # Whether an ancestor exposes a class method with the same name and parameter types (needs override)
    def self.overrides_cmethod?(model, e)
      model.ancestors(e.cls).any? do |a|
        model.members(a).any? { |x| x.role == "cmethod" && x.rmeth == e.rmeth && x.host_params.map { |p| p.ty.rbs } == e.host_params.map { |p| p.ty.rbs } }
      end
    end

    def self.func_swift(lib, model, e)
      sig = []
      pre = []
      late = []   # statements right before the native call (Proc boxes, so a throw while preparing other args can't leak them)
      args = []
      needs_args = false
      e.host_params.each do |p|
        t = p.ty
        label = Names.camel(p.name)
        n = ident(label)
        v = "spb_" + label
        sig.push("#{n}: #{sw_type(t)}")
        nil_flag = "(#{n} == nil ? 1 : 0)"
        case t.kind
        when "int"
          args.push(t.nullable ? "Int64(#{n} ?? 0)" : "Int64(#{n})")
        when "float"
          args.push(t.nullable ? "#{n} ?? 0" : n)
        when "bool"
          args.push("#{n} ? 1 : 0")
        when "str"
          pre.push("let (#{v}, #{v}Len) = spbArgs.bytes(#{t.nullable ? "#{n} ?? \"\"" : n})")
          args.push(v, "#{v}Len")
          needs_args = true
        when "int_array", "float_array"
          f = t.kind == "int_array" ? "ints" : "doubles"
          pre.push("let (#{v}, #{v}Len) = spbArgs.#{f}(#{t.nullable ? "#{n} ?? []" : n})")
          args.push(v, "#{v}Len")
          needs_args = true
        when "str_array"
          pre.push("let (#{v}, #{v}Lens, #{v}Len) = spbArgs.strings(#{t.nullable ? "#{n} ?? []" : n})")
          args.push(v, "#{v}Lens", "#{v}Len")
          needs_args = true
        when "str_int_hash", "str_str_hash", "int_int_hash", "int_str_hash"
          # Keys and values must stay in the same order
          pre.push("let #{v}Pairs = Array(#{t.nullable ? "#{n} ?? [:]" : n})")
          if t.kind.start_with?("str_")
            pre.push("let (#{v}K, #{v}KLens, #{v}Len) = spbArgs.strings(#{v}Pairs.map { $0.key })")
            args.push("#{v}K", "#{v}KLens")
          else
            pre.push("let (#{v}K, #{v}Len) = spbArgs.ints(#{v}Pairs.map { $0.key })")
            args.push("#{v}K")
          end
          if t.kind.end_with?("_str_hash")
            pre.push("let (#{v}V, #{v}VLens, _) = spbArgs.strings(#{v}Pairs.map { $0.value })")
            args.push("#{v}V", "#{v}VLens")
          else
            pre.push("let (#{v}V, _) = spbArgs.ints(#{v}Pairs.map { $0.value })")
            args.push("#{v}V")
          end
          args.push("#{v}Len")
          needs_args = true
        when "proc"
          # Proc: box the closure (passRetained) and pass it with a trampoline and a release closure.
          # Native code calls release once, after the core drops the Proc or if passing it failed.
          sig.pop
          ft = proc_fn_type(t.sig, true)
          box = "SpbProcBox<#{ft}>"
          if t.nullable
            sig.push("#{n}: (#{ft})?")
          else
            sig.push("#{n}: @escaping #{ft}")
          end
          tramp = tramp_closure(t.sig, box, "run")
          rel = "{ ctx in Unmanaged<#{box}>.fromOpaque(ctx!).release() }"
          if t.nullable
            late.push("let #{v}Ctx = #{n}.map { Unmanaged.passRetained(#{box}($0)).toOpaque() }")
            args.push("#{n} == nil ? nil : #{tramp}", "#{v}Ctx", "#{n} == nil ? nil : #{rel}")
          else
            late.push("let #{v}Ctx = Unmanaged.passRetained(#{box}(#{n})).toOpaque()")
            args.push(tramp, "#{v}Ctx", rel)
          end
          next
        when "obj"
          # nil objects are NULL handles (no nil flag)
          args.push(t.nullable ? "#{n}?.spbHandle" : "#{n}.spbHandle")
          next
        when "obj_array"
          pre.push("let (#{v}, #{v}Len) = spbArgs.handles(#{t.nullable ? "(#{n} ?? [])" : n}.map { $0.spbHandle })")
          args.push(v, "#{v}Len")
          needs_args = true
        when "str_obj_hash", "int_obj_hash"
          pre.push("let #{v}Pairs = Array(#{t.nullable ? "#{n} ?? [:]" : n})")
          if t.kind == "str_obj_hash"
            pre.push("let (#{v}K, #{v}KLens, #{v}Len) = spbArgs.strings(#{v}Pairs.map { $0.key })")
            args.push("#{v}K", "#{v}KLens")
          else
            pre.push("let (#{v}K, #{v}Len) = spbArgs.ints(#{v}Pairs.map { $0.key })")
            args.push("#{v}K")
          end
          pre.push("let (#{v}V, _) = spbArgs.handles(#{v}Pairs.map { $0.value.spbHandle })")
          args.push("#{v}V", "#{v}Len")
          needs_args = true
        else
          raise Error, "#{e.ruby_name}: Swift does not support argument type `#{t.rbs}` yet"
        end
        args.push(nil_flag) if t.nullable
      end

      # Block: a non-escaping closure, held in an SpbBlockState as ctx only for the call
      if e.block
        bn = e.host_params.any? { |p| Names.camel(p.name) == "block" } ? "spbBlock" : "block"
        bft = proc_fn_type(e.block, false)
        sig.push("#{bn}: #{bft}")
        args.push(tramp_closure(e.block, "SpbBlockState<#{bft}>", "run"), "Unmanaged.passUnretained(spbBlk).toOpaque()")
      end

      r = e.ret
      outs = []
      ret = []
      case r.kind
      when "void"
        nil
      when "proc"
        # Wrap the returned Proc id (0 for nil) in a class that releases it in deinit
        outs.push("var spbOut: Int64 = 0")
        args.push("&spbOut")
        ret.push("if spbOut == 0 { return nil }") if r.nullable
        ret.push("return #{Names.proc_struct(e)}(spbId: spbOut)")
      when "int", "float"
        outs.push("var spbOut: #{r.kind == "int" ? "Int64" : "Double"} = 0")
        args.push("&spbOut")
        ret.push(r.kind == "int" ? "return Int(spbOut)" : "return spbOut")
      when "bool"
        outs.push("var spbOut: UInt8 = 0")
        args.push("&spbOut")
        ret.push("return spbOut != 0")
      when "str"
        outs.push("var spbOut = spb_bytes()")
        args.push("&spbOut")
        ret.push("return try spbTakeString(spbOut)")
      when "int_array"
        outs.push("var spbOut = spb_list()")
        args.push("&spbOut")
        ret.push("return spbTakeInts(spbOut)")
      when "float_array"
        outs.push("var spbOut = spb_list()")
        args.push("&spbOut")
        ret.push("return spbTakeDoubles(spbOut)")
      when "str_array"
        outs.push("var spbOut = spb_list()")
        args.push("&spbOut")
        ret.push("return try spbTakeStrings(spbOut)")
      when "str_int_hash", "str_str_hash", "int_int_hash", "int_str_hash"
        outs.push("var spbOutKeys = spb_list()", "var spbOutVals = spb_list()")
        args.push("&spbOutKeys", "&spbOutVals")
        # Take values first. spbTake* frees its own buffer even when throwing, so only the keys need freeing on failure
        vt = r.kind.end_with?("_str_hash") ? "String" : "Int"
        if r.kind.end_with?("_str_hash")
          ret.push("let spbVals: [#{vt}]",
                   "do { spbVals = try spbTakeStrings(spbOutVals) } catch { spb_#{lib}_free(spbOutKeys.ptr); throw error }")
        else
          ret.push("let spbVals = spbTakeInts(spbOutVals)")
        end
        ret.push(r.kind.start_with?("str_") ? "return spbDict(try spbTakeStrings(spbOutKeys), spbVals)" : "return spbDict(spbTakeInts(spbOutKeys), spbVals)")
      when "obj"
        # The returned handle already owns one reference; wrap it directly (released in deinit)
        outs.push("var spbOut: UnsafeMutableRawPointer? = nil")
        args.push("&spbOut")
        if e.role == "ctor"
          ret.push("return spbOut!")
        elsif r.nullable
          ret.push("guard let spbH = spbOut else { return nil }", "return spbWrap#{r.cls}(spbH)")
        else
          ret.push("return spbWrap#{r.cls}(spbOut!)")
        end
      when "obj_array"
        outs.push("var spbOut = spb_list()")
        args.push("&spbOut")
        ret.push("return spbTakeHandles(spbOut).map { spbWrap#{r.cls}($0) }")
      when "str_obj_hash", "int_obj_hash"
        # Wrap values first so they're released by deinit if key UTF-8 validation throws
        outs.push("var spbOutKeys = spb_list()", "var spbOutVals = spb_list()")
        args.push("&spbOutKeys", "&spbOutVals")
        ret.push("let spbVals = spbTakeHandles(spbOutVals).map { spbWrap#{r.cls}($0) }")
        ret.push(r.kind == "str_obj_hash" ? "return spbDict(try spbTakeStrings(spbOutKeys), spbVals)" : "return spbDict(spbTakeInts(spbOutKeys), spbVals)")
      else
        raise Error, "#{e.ruby_name}: Swift does not support return value type `#{r.rbs}` yet"
      end
      if r.nullable && r.kind != "void" && !r.obj? && !r.proc?
        outs.push("var spbOutNil: UInt8 = 0")
        args.push("&spbOutNil")
        ret.unshift("if spbOutNil != 0 { return nil }")
      end
      outs.push("var spbErr = spb_error()")
      args.push("&spbErr")

      # Receiver for instance methods; Proc id for proc calls
      args.unshift("spbHandle") if e.role == "method"
      args.unshift("spbId") if e.role == "proc_call"
      lines = []
      if needs_args
        lines.push("let spbArgs = SpbArgs()", "defer { spbArgs.free() }")
      end
      lines.concat(pre)
      lines.concat(outs)
      lines.concat(late)
      lines.push("let spbRc = #{Names.shim_func(lib, e)}(#{args.join(", ")})")
      if e.block
        # Rethrows the closure's original error if the call failed because of it
        lines.push("try spbBlk.done(spbRc, &spbErr)")
      else
        lines.push("try spbCheck(spbRc, &spbErr)")
      end
      lines.concat(ret)
      if e.block
        # withoutActuallyEscaping lets the state hold the closure for the call (traps at runtime if it outlives it)
        lines = ["return try withoutActuallyEscaping(#{bn}) { spbF in", "    let spbBlk = SpbBlockState(spbF)"] +
                lines.map { |l| "    " + l } + ["}"]
      end
      rtype = r.void? ? "" : " -> " + (r.proc? ? Names.proc_struct(e) + (r.nullable ? "?" : "") : sw_type(r))
      rbs = "(#{e.host_params.map { |p| p.ty.rbs }.join(", ")}) -> #{r.rbs}"
      doc = "    /// `#{e.ruby_name}`: `#{rbs}`\n    /// - Throws: `SpinelError` when Ruby raises an exception\n"
      code = lines.map { |l| "        " + l }.join("\n") + "\n    }\n"
      if e.role == "ctor"
        # new: a private static func creates the handle and a convenience init wraps it
        labels = e.host_params.map { |p| l = Names.camel(p.name); "#{ident(l)}: #{ident(l)}" }
        return doc + "    public convenience init(#{sig.join(", ")}) throws {\n" \
                     "        self.init(spb#{e.cls}: try #{e.cls}.spbNew(#{labels.join(", ")}))\n    }\n\n" \
                     "    private static func spbNew(#{sig.join(", ")}) throws -> UnsafeMutableRawPointer {\n" + code
      end
      if e.role == "proc_call"
        # Called like a function (no labels)
        sig2 = sig.map { |x| "_ " + x }
        return "    /// Calls the Proc: `#{rbs}`\n    /// - Throws: `SpinelError` when Ruby raises an exception\n" \
               "    public func callAsFunction(#{sig2.join(", ")}) throws#{rtype} {\n" + code
      end
      name = func_name(e.role == "fn" ? e.meth : e.rmeth)
      kw = case e.role
           when "method" then "public func"
           when "cmethod" then overrides_cmethod?(model, e) ? "public override class func" : "public class func"
           else "public static func"
           end
      out = doc + "    #{kw} #{name}(#{sig.join(", ")}) throws#{rtype} {\n" + code
      # Async overload with the same name (Swift picks it in async contexts); runs the sync version on a background
      # thread. Skipped for block-taking methods (blocks are promised to run on the calling thread).
      return out if e.block
      labels = e.host_params.map { |p| l = Names.camel(p.name); "#{ident(l)}: #{ident(l)}" }
      recv = e.role == "method" ? "self." : "Self."
      out + "\n    /// Async version of `#{e.ruby_name}` (runs on a background thread and awaits)\n" \
            "    @available(macOS 10.15, iOS 13.0, *)\n" \
            "    #{kw} #{name}(#{sig.join(", ")}) async throws#{rtype} {\n" \
            "        try await spbAsync { try #{recv}#{name}(#{labels.join(", ")}) }\n    }\n"
    end
  end
end
