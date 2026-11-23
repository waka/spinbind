# Swift のパッケージ（SwiftPM）を生成する。
#
# - bindings/swift/ に Package.swift、C のヘッダを読み込む module map（Sources/C<Module>/）、
#   安全な API（Sources/<Module>/）を置く
# - Ruby のモジュールは enum の static func、例外は throws（SpinelError）、nil 許容は Optional
# - 引数ラベルは Ruby の引数名（snake_case は camelCase）。Integer は Int（64 ビットの環境だけが対象）
# - ネイティブライブラリは静的リンクする（bindings/native/<rid>/lib<lib>.a）
module Spinbind
  module Generator::Swift
    KEYWORDS = ["associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func", "import", "init",
                "inout", "internal", "let", "open", "operator", "private", "precedencegroup", "protocol", "public",
                "rethrows", "static", "struct", "subscript", "typealias", "var", "break", "case", "catch", "continue",
                "default", "defer", "do", "else", "fallthrough", "for", "guard", "if", "in", "repeat", "return",
                "throw", "switch", "where", "while", "Any", "as", "await", "false", "is", "nil", "self", "Self",
                "super", "throws", "true", "try", "async", "some", "any", "consume", "copy", "borrowing", "consuming"]

    # 予約語はバッククォートで囲む
    def self.ident(name)
      KEYWORDS.include?(name) ? "`" + name + "`" : name
    end

    # Ruby のメソッド名 -> Swift の関数名（valid? -> isValid、save! -> saveBang）
    def self.func_name(meth)
      return ident("is" + Names.pascal(meth[0, meth.length - 1])) if meth.end_with?("?")
      return ident(Names.camel(meth[0, meth.length - 1]) + "Bang") if meth.end_with?("!")
      ident(Names.camel(meth))
    end

    def self.module_name(config)
      config.swift_module
    end

    # Swift の型（引数・戻り値）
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
             else raise Error, "Swift はまだ型 `#{t.rbs}` に対応していません"
             end
      t.nullable ? base + "?" : base
    end

    # ブロック・Proc の引数の Swift の型
    def self.block_arg_type(t)
      { "int" => "Int", "float" => "Double", "bool" => "Bool", "str" => "String" }[t.kind] || t.cls
    end

    def self.block_ret_type(t)
      t.kind == "void" ? "Void" : block_arg_type(t)
    end

    # クロージャの型。sendable なら Proc（後でどのスレッドから呼ばれるか分からない）
    def self.proc_fn_type(bsig, sendable)
      (sendable ? "@Sendable " : "") + "(#{bsig.params.map { |t| block_arg_type(t) }.join(", ")}) throws -> #{block_ret_type(bsig.ret)}"
    end

    # 中継の @convention(c) クロージャ。state は ctx から取り出す状態（ブロックは SpbBlockState、Proc は SpbProcBox）、
    # run は状態の実行のメソッド。C の引数の名前は Generator::Shim.sig_c_params と同じ
    def self.tramp_closure(bsig, state, run)
      names = Generator::Shim.sig_c_params(bsig).map { |d| Generator::Shim.param_name(d) }
      cargs = []
      bsig.params.each_with_index do |t, i|
        cargs.push(case t.kind
                   when "int" then "Int(a#{i})"
                   when "float" then "a#{i}"
                   when "bool" then "a#{i} != 0"
                   when "str" then "try spbDecode(a#{i}, a#{i}_len, \"passed to the block\")"
                   # 借りたハンドルに参照を 1 つ足して包む（外へ持ち出してよい）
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

    # 生成先は bindings/swift/<Module>/。SwiftPM はパッケージをディレクトリ名で見分けるので、
    # bindings/swift/ に直接置くと、アプリのディレクトリ名も swift のときに同じパッケージとみなされてしまう
    def self.generate(config, model, info)
      mod = module_name(config)
      dir = File.join(config.out_dir, "swift", mod)
      cmod = "C" + mod
      csrc = File.join(dir, "Sources", cmod)
      src = File.join(dir, "Sources", mod)
      Util.mkdir_p(csrc)
      Util.mkdir_p(src)
      # 前回の生成物（.swift）を消す。モジュールを外したときに古いファイルがコンパイルされないように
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

    # Package.swift。xcframework があればそれを binaryTarget で使う（macOS と iOS）。無ければネイティブライブラリを、
    # このファイルからの相対位置（../../native/<rid>/）から静的リンクする。unsafeFlags を使うので、アプリからはパスで依存する（.package(path:)）
    def self.package_swift(config, info)
      mod = module_name(config)
      lib = config.lib_name
      # iOS 向けのライブラリは、spinbind がその版を最小としてビルドする
      platforms = config.platforms.include?("ios") ? "\n    platforms: [.iOS(\"#{Platform::Ios::MIN_VERSION}\")]," : ""
      <<SW
// swift-tools-version:5.9
// Generated by spinbind. Do not edit.
import PackageDescription
import Foundation

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

// macOS と iOS では、このディレクトリの C#{mod}.xcframework（spinbind が macOS の上で作る）があればそれを使う。
// iOS 向けのビルドでも、このマニフェストは macOS の上で評価されるので、iOS は xcframework が必須（下の rid の静的ライブラリは使えない）。
// binaryTarget なので unsafeFlags が要らず、git の URL で依存しても、Xcode のプロジェクトからでも使える。
// 静的ライブラリが必要とするシステムライブラリは、隣の C#{mod}.libs から読む
#if os(macOS)
let useXCFramework = FileManager.default.fileExists(atPath: here.appendingPathComponent("C#{mod}.xcframework").path)
#else
let useXCFramework = false
#endif

// それ以外（Linux と、xcframework の無い macOS）は、bindings/native/<rid>/lib#{lib}.a を静的リンクする
// （このファイルからの相対位置）。システムライブラリは同じ場所の #{lib}.libs から読む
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

// <lib>.libs（静的ライブラリが必要とするシステムライブラリ）から、ライブラリ（-l<名前>）とフレームワーク（-framework <名前>）だけを取り出す。
// それ以外の語はリンカに渡さない（依存パッケージの ffi_lib から来る値なので、任意のリンカの指定を混ぜさせない）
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

    # macOS の上で、bindings/native の静的ライブラリから C<Module>.xcframework を作る（ヘッダと module map を入れる）。
    # 入れるのは macOS（osx-arm64 と osx-x64 の両方があれば lipo で 1 つにまとめる）、iOS の実機（ios-arm64）、
    # iOS シミュレーター（iossimulator-arm64）のうち、あるもの。xcodebuild が無ければ（コマンドラインツールだけなど）警告して飛ばす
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
        $stderr.puts "spinbind: 警告: xcodebuild が無いので C#{mod}.xcframework を作りません（Xcode を入れると作れます）"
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
        raise Error, "lipo で静的ライブラリをまとめられませんでした" unless Util.run("lipo -create " + macs.map { |l| Util.shq(l) }.join(" ") + " -output " + Util.shq(a), true)
        libs.unshift(a)
      elsif macs.length == 1
        libs.unshift(macs[0])
      end
      out = File.join(dir, "C" + mod + ".xcframework")
      Util.run("rm -rf " + Util.shq(out), true)
      cmd = "xcodebuild -create-xcframework " + libs.map { |l| "-library " + Util.shq(l) + " -headers " + Util.shq(hdrs) }.join(" ") +
            " -output " + Util.shq(out) + " > /dev/null"
      raise Error, "C#{mod}.xcframework を作れませんでした（xcodebuild -create-xcframework）" unless Util.run(cmd, true)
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

/// 同期版の呼び出しを裏のスレッドで実行して待つ（async 版の関数が使う）
@available(macOS 10.15, iOS 13.0, *)
func spbAsync<T: Sendable>(_ f: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
        DispatchQueue.global().async { c.resume(with: Result { try f() }) }
    }
}

/// Ruby 側で raise された例外
public struct SpinelError: Error, CustomStringConvertible, Sendable, Equatable {
    /// 例外クラス名（ArgumentError など）
    public let className: String
    /// 例外メッセージ
    public let message: String

    public init(className: String, message: String) {
        self.className = className
        self.message = message
    }

    public var description: String { className + ": " + message }
}

/// 1 回の呼び出しの引数を置くメモリ。free でまとめて解放する（呼ぶ側は defer で free する）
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

/// 借りたハンドルに参照を 1 つ足す（包んだオブジェクトの deinit で release される）
func spbRetained(_ h: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer {
    spb_#{lib}_retain(h)
    return h
}

/// spb_#{lib}_alloc で確保して UTF-8 で書く（ネイティブ側がコピーして解放する）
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

/// 投げられたエラーを Ruby の例外のクラス名とメッセージにする（SpinelError はそのクラス、それ以外は RuntimeError）
private func spbSetThrown(_ err: UnsafeMutablePointer<spb_error>?, _ error: Error) {
    if let e = error as? SpinelError {
        spbSetErr(err, e.className, e.message)
    } else {
        spbSetErr(err, "RuntimeError", String(reflecting: type(of: error)) + ": " + String(describing: error))
    }
}

/// ブロックとして渡したクロージャと、その実行の状態（1 回の呼び出しの間だけ使う）
final class SpbBlockState<F> {
    let f: F
    private var busy = false
    private var thrown: Error?

    init(_ f: F) { self.f = f }

    /// 中継のクロージャから呼ぶ。結果を put で書くか、投げたエラーを Ruby の例外にする（0 = 成功、1 = 例外）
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

    /// 呼び出しの後始末。失敗していて、クロージャが投げていれば、その元のエラーを投げ直す
    func done(_ rc: Int32, _ err: inout spb_error) throws {
        if rc != 0, let t = thrown {
            spb_#{lib}_error_free(&err)
            throw t
        }
        try spbCheck(rc, &err)
    }
}

/// Proc（コアが保存して後で呼ぶ）として渡したクロージャ。ネイティブ側が解放を呼ぶまで保持される
final class SpbProcBox<F>: @unchecked Sendable {
    let f: F

    init(_ f: F) { self.f = f }

    /// 中継のクロージャから呼ぶ（どのスレッドからでも、同時にでも呼ばれうる）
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

/// 返ったハンドルの配列（各ハンドルは参照を 1 つ持つ。呼ぶ側が包む）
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

/// 不正な UTF-8 は置き換えずに EncodingError にする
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

/// Ruby の `#{mod}` モジュール
public enum #{mod} {
#{body.chomp}
}
SW
    end

    # 公開クラス。根のクラスがハンドルを持ち、deinit で release する。Ruby の継承は Swift のクラスの継承にする。
    # 各クラスは専用のラベルの指定イニシャライザ（init(spb<Cls>:)）を持つ。指定イニシャライザを宣言したクラスは
    # 親のイニシャライザを継承しないので、子で親の new（Ruby の親のインスタンスを作る）を呼べてしまうことがない
    def self.class_swift(config, model, cls)
      lib = config.lib_name
      parent = model.parent(cls)
      body = ""
      model.members(cls).each do |e|
        # 公開された祖先にある名前のインスタンスメソッドは継承して使う（Ruby 側で子の実装に振り分けられる）
        next if e.role == "method" && model.inherited_member?(cls, e.rmeth)
        body += "\n" + func_swift(lib, model, e)
      end
      final = model.subclasses?(cls) ? "" : "final "
      # 返ったハンドルを、実際のクラス（一番近い公開クラス）のオブジェクトとして包む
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
/// Ruby の `#{cls}` クラスのインスタンス（への参照）。最後の参照が無くなると、Ruby 側で GC の対象になる
public #{final}class #{cls}: @unchecked Sendable {
    let spbHandle: UnsafeMutableRawPointer

    init(spb#{cls} h: UnsafeMutableRawPointer) { spbHandle = h }

    deinit { spb_#{lib}_release(spbHandle) }

    /// 同じ Ruby オブジェクトを指しているか（Ruby の `equal?`）
    public func sameObject(_ other: #{cls}) -> Bool { spbHandle == other.spbHandle }
SW
             else
               <<SW
/// Ruby の `#{cls}` クラス（`#{parent}` の子クラス）のインスタンス（への参照）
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

    # メソッドが返した Proc を包むクラス。中身はファサードの Proc の表の番号。callAsFunction で呼び、deinit で手放す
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

/// `#{e.ruby_name}` が返す Proc（`#{rbs}`）。関数のように呼ぶ（`callAsFunction`）。最後の参照が無くなると手放す（コアの GC の対象に戻る）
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

    # 祖先が同じ名前・同じ引数の型のクラスメソッドを公開しているか（override にする）
    def self.overrides_cmethod?(model, e)
      model.ancestors(e.cls).any? do |a|
        model.members(a).any? { |x| x.role == "cmethod" && x.rmeth == e.rmeth && x.host_params.map { |p| p.ty.rbs } == e.host_params.map { |p| p.ty.rbs } }
      end
    end

    # 1 メソッド分の関数
    def self.func_swift(lib, model, e)
      sig = []
      pre = []
      late = []   # ネイティブの呼び出しの直前に置く文（Proc の箱。ほかの引数の準備で投げても漏らさない）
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
          # キーと値を同じ順に並べる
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
          # Proc: クロージャを箱に入れて保持し（passRetained）、中継のクロージャと解放のクロージャと一緒に渡す。
          # ネイティブ側が、コアが Proc を手放した後か、渡せなかったときに解放を 1 回呼ぶ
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
          # オブジェクトの nil は NULL ハンドル（nil フラグは無い）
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
          raise Error, "#{e.ruby_name}: Swift はまだ引数の型 `#{t.rbs}` に対応していません"
        end
        args.push(nil_flag) if t.nullable
      end

      # ブロック: エスケープしないクロージャ。呼び出しの間だけ SpbBlockState に入れて ctx にする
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
        # 返した Proc の番号（nil なら 0）を、deinit で手放すクラスに包む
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
        # 値を先に取り出す。spbTake* は投げても自分の領域は解放するので、値の取り出しで投げたらキーの領域だけ解放する
        vt = r.kind.end_with?("_str_hash") ? "String" : "Int"
        if r.kind.end_with?("_str_hash")
          ret.push("let spbVals: [#{vt}]",
                   "do { spbVals = try spbTakeStrings(spbOutVals) } catch { spb_#{lib}_free(spbOutKeys.ptr); throw error }")
        else
          ret.push("let spbVals = spbTakeInts(spbOutVals)")
        end
        ret.push(r.kind.start_with?("str_") ? "return spbDict(try spbTakeStrings(spbOutKeys), spbVals)" : "return spbDict(spbTakeInts(spbOutKeys), spbVals)")
      when "obj"
        # 返ったハンドルは参照を 1 つ持っているので、そのまま包む（deinit で release）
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
        # 値を先に包む。キーの UTF-8 の検査で投げても、包んだ値は deinit で release される
        outs.push("var spbOutKeys = spb_list()", "var spbOutVals = spb_list()")
        args.push("&spbOutKeys", "&spbOutVals")
        ret.push("let spbVals = spbTakeHandles(spbOutVals).map { spbWrap#{r.cls}($0) }")
        ret.push(r.kind == "str_obj_hash" ? "return spbDict(try spbTakeStrings(spbOutKeys), spbVals)" : "return spbDict(spbTakeInts(spbOutKeys), spbVals)")
      else
        raise Error, "#{e.ruby_name}: Swift はまだ戻り値の型 `#{r.rbs}` に対応していません"
      end
      if r.nullable && r.kind != "void" && !r.obj? && !r.proc?
        outs.push("var spbOutNil: UInt8 = 0")
        args.push("&spbOutNil")
        ret.unshift("if spbOutNil != 0 { return nil }")
      end
      outs.push("var spbErr = spb_error()")
      args.push("&spbErr")

      # インスタンスメソッドのレシーバ、返した Proc の番号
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
        # 呼び出しが失敗して、クロージャが投げていれば、その元のエラーを投げ直す
        lines.push("try spbBlk.done(spbRc, &spbErr)")
      else
        lines.push("try spbCheck(spbRc, &spbErr)")
      end
      lines.concat(ret)
      if e.block
        # withoutActuallyEscaping: クロージャを呼び出しの間だけ状態に入れる（呼び出しの後に残っていれば実行時に止まる）
        lines = ["return try withoutActuallyEscaping(#{bn}) { spbF in", "    let spbBlk = SpbBlockState(spbF)"] +
                lines.map { |l| "    " + l } + ["}"]
      end
      rtype = r.void? ? "" : " -> " + (r.proc? ? Names.proc_struct(e) + (r.nullable ? "?" : "") : sw_type(r))
      rbs = "(#{e.host_params.map { |p| p.ty.rbs }.join(", ")}) -> #{r.rbs}"
      doc = "    /// `#{e.ruby_name}`: `#{rbs}`\n    /// - Throws: Ruby 側で例外が raise されたとき `SpinelError`\n"
      code = lines.map { |l| "        " + l }.join("\n") + "\n    }\n"
      if e.role == "ctor"
        # new: ハンドルを作る private な static func と、それを包む convenience init
        labels = e.host_params.map { |p| l = Names.camel(p.name); "#{ident(l)}: #{ident(l)}" }
        return doc + "    public convenience init(#{sig.join(", ")}) throws {\n" \
                     "        self.init(spb#{e.cls}: try #{e.cls}.spbNew(#{labels.join(", ")}))\n    }\n\n" \
                     "    private static func spbNew(#{sig.join(", ")}) throws -> UnsafeMutableRawPointer {\n" + code
      end
      if e.role == "proc_call"
        # 関数のように呼ぶ（ラベルなし）
        sig2 = sig.map { |x| "_ " + x }
        return "    /// Proc を呼ぶ: `#{rbs}`\n    /// - Throws: Ruby 側で例外が raise されたとき `SpinelError`\n" \
               "    public func callAsFunction(#{sig2.join(", ")}) throws#{rtype} {\n" + code
      end
      name = func_name(e.role == "fn" ? e.meth : e.rmeth)
      kw = case e.role
           when "method" then "public func"
           when "cmethod" then overrides_cmethod?(model, e) ? "public override class func" : "public class func"
           else "public static func"
           end
      out = doc + "    #{kw} #{name}(#{sig.join(", ")}) throws#{rtype} {\n" + code
      # async 版: 同じ名前で async throws。裏のスレッドで同期版を呼んで待つ（async の文脈では Swift がこちらを選ぶ）。
      # ブロックを取るものは作らない（ブロックは呼び出したスレッドで動く約束なので、裏のスレッドで動かす async 版と合わない）
      return out if e.block
      labels = e.host_params.map { |p| l = Names.camel(p.name); "#{ident(l)}: #{ident(l)}" }
      recv = e.role == "method" ? "self." : "Self."
      out + "\n    /// `#{e.ruby_name}` の async 版（裏のスレッドで呼んで待つ）\n" \
            "    @available(macOS 10.15, iOS 13.0, *)\n" \
            "    #{kw} #{name}(#{sig.join(", ")}) async throws#{rtype} {\n" \
            "        try await spbAsync { try #{recv}#{name}(#{labels.join(", ")}) }\n    }\n"
    end
  end
end
