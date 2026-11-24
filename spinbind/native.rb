# ネイティブライブラリをビルドする。
#
# コンパイルに必要なフラグは `spinel --print-build -c` が出す材料（cflag / include /
# define / link / runtime / lib）を基にし、プラットフォームごとの差（PIC 版ランタイム、
# Windows 用ランタイムとフラグ）は Platform::* が埋める。
module Spinbind
  class BuildInfo
    attr_reader :cflags, :includes, :defines, :links, :runtime, :libs

    def self.parse(text)
      b = BuildInfo.new
      text.split("\n").each do |line|
        sp = line.index(" ")
        next if sp.nil?
        b.add(line[0, sp], line[sp + 1, line.length - sp - 1].strip)
      end
      b
    end

    def initialize
      @cflags = []
      @includes = []
      @defines = []
      @links = []
      @runtime = ""
      @libs = []
    end

    def add(kind, val)
      case kind
      when "cflag" then @cflags.push(val)
      when "include" then @includes.push(val)
      when "define" then @defines.push(val)
      when "link" then @links.push(val)
      when "runtime" then @runtime = val
      when "lib" then @libs.push(val)
      end
    end
  end

  module Native
    PLATFORMS = ["linux", "windows", "macos", "ios", "android"]
    # 各プラットフォームをビルドできるホストの OS（windows は Linux から mingw-w64 でクロスビルドする。
    # macos は macOS の上だけ。ios は macOS の上で Xcode の clang で、android は Linux か macOS の上で NDK の clang でクロスビルドする）
    BUILD_HOSTS = { "linux" => ["linux"], "windows" => ["linux"], "macos" => ["macos"], "ios" => ["macos"], "android" => ["linux", "macos"] }

    # 静的ライブラリで公開するシンボル。Kotlin の JNI のグルー（Java_*）は JVM が読み込む共有ライブラリでしか使わないので、
    # 静的ライブラリではローカルにする（静的ライブラリが公開するのは spb_<lib>_* だけ）
    def self.static_exports(exports)
      exports.reject { |e| e.start_with?("Java_") }
    end

    # 静的リンクする側が追加でリンクすべきシステムライブラリ（<lib>.libs。1 行 1 フラグ）を書く
    def self.write_libs(out_dir, lib, info)
      File.write(File.join(out_dir, lib + ".libs"), info.libs.join("\n") + "\n")
    end

    # 非 PIC のアーカイブ / オブジェクトのパスを PIC 版に変える（foo.a -> foo_pic.a）
    def self.pic_path(path)
      dot = path.rindex(".")
      return path + "_pic" if dot.nil?
      path[0, dot] + "_pic" + path[dot, path.length - dot]
    end

    # spin がパッケージの C をコンパイルして置くキャッシュ（spin と同じ規則）
    def self.spin_native_cache
      d = ENV["SPIN_NATIVE_CACHE"].to_s
      return File.expand_path(d) if d != ""
      base = ENV["XDG_CACHE_HOME"].to_s
      base = File.join(ENV["HOME"].to_s, ".cache") if base == ""
      File.join(base, "spin", "native")
    end

    # spin パッケージが同梱する C のオブジェクト（spin のキャッシュの中）を、
    # "<パッケージ>-<版> の <パス>.c" の形で読める名前にする。キャッシュの外のものは nil
    def self.carried_c_name(obj)
      cache = spin_native_cache + "/"
      return nil unless obj.start_with?(cache)
      rest = obj[cache.length, obj.length - cache.length]
      slash = rest.index("/")
      return nil if slash.nil?
      # ディレクトリ名は <パッケージ>-<版>-<コンパイラ>。最後の - から後ろ（コンパイラ）を落とす
      dir = rest[0, slash]
      dash = dir.rindex("-")
      pkg = dash.nil? ? dir : dir[0, dash]
      rel = rest[slash + 1, rest.length - slash - 1]
      rel = rel[0, rel.length - 2] + ".c" if rel.end_with?(".o")
      pkg + " の " + rel
    end

    # spin パッケージが同梱する C にはつながないことを、どのパッケージが原因かと、どうすればよいかを添えて伝える
    def self.carried_c_error(objs, rid)
      names = objs.map { |o| carried_c_name(o) }.compact.uniq
      return nil if names.empty?
      Error.new("spin パッケージが同梱する C（#{names.join("、")}）は、spinbind では使えません（#{rid}）。\n" \
                "  spin はパッケージの C を実行ファイル向けにしかコンパイルしないため、共有ライブラリ用の位置独立コード（-fPIC）や\n" \
                "  Windows 向けのオブジェクトがありません。そのパッケージを使わないようにする（C を同梱しないパッケージに替える）か、\n" \
                "  その C のライブラリをホスト（Rust / C#）から直接使ってください")
    end

    # プラットフォームの名前から、ビルドする規則の一覧を作る（ios は実機用とシミュレーター用の 2 つ）。
    # scratch はプラットフォームごとの作業ディレクトリの親
    def self.platforms(name, tc, scratch)
      return [Platform::Linux.new(sub(scratch, name))] if name == "linux"
      return [Platform::Windows.new(tc, sub(scratch, name))] if name == "windows"
      return [Platform::Macos.new(tc, sub(scratch, name))] if name == "macos"
      return [Platform::Ios.new(tc, sub(scratch, "ios"), false), Platform::Ios.new(tc, sub(scratch, "iossimulator"), true)] if name == "ios"
      return [Platform::Android.new(tc, sub(scratch, "android-arm64"), "arm64"), Platform::Android.new(tc, sub(scratch, "android-x64"), "x64")] if name == "android"
      raise Error, "[spinbind] platforms の未知の値です: #{name}（#{PLATFORMS.join(" / ")}）"
    end

    def self.sub(parent, name)
      d = File.join(parent, name)
      Util.mkdir_p(d)
      d
    end

    # 公開ヘッダを書き、各プラットフォームのライブラリを作る。作ったファイルのパスを返す
    def self.build(config, tc, model, info, core_c)
      # スレッドを使うコア（-DSP_THREADS）は、shim がディスパッチスレッド方式になる（C のプリプロセッサで切り替わる）。
      # ランタイムの mt 版は各プラットフォームの runtime_inputs が選ぶ
      lib = config.lib_name
      native_dir = File.join(config.out_dir, "native")
      Util.mkdir_p(native_dir)
      header = File.join(native_dir, lib + ".h")
      File.write(header, Generator::Shim.header(lib, model))
      shim_c = File.join(config.build_dir, lib + "_shim.c")
      File.write(shim_c, Generator::Shim.source(lib, model, File.basename(core_c, ".c") + ".h", config.concurrent))
      exports = model.entries.map { |e| Names.shim_func(lib, e) } +
                ["spb_#{lib}_free", "spb_#{lib}_alloc", "spb_#{lib}_error_free", "spb_#{lib}_retain", "spb_#{lib}_release"]
      exports += ["spb_#{lib}_class_of", "spb_#{lib}_is_a"] unless model.classes.empty?

      # Kotlin のグルー（JNI）。Linux・macOS・Android 向けのライブラリに一緒にリンクする
      jni_c = ""
      if config.targets.include?("kotlin")
        jni_c = File.join(config.build_dir, lib + "_jni.c")
        File.write(jni_c, Generator::Kotlin.jni_source(config, model))
      end

      outs = [header]
      # このホストでビルドできないプラットフォームは、警告を出して飛ばす（同じ spin.toml を Linux と macOS の両方で使えるように）
      host = Util.host_os(config.build_dir)
      buildable = config.platforms.select { |p| BUILD_HOSTS[p].include?(host) }
      (config.platforms - buildable).each do |p|
        $stderr.puts "spinbind: 警告: #{p} 向けのネイティブライブラリは、このホスト（#{host}）ではビルドできないので飛ばします"
      end
      raise Error, "[spinbind] platforms に、このホスト（#{host}）でビルドできるものがありません（#{config.platforms.join(" / ")}）" if buildable.empty?
      pfs = []
      buildable.each do |name|
        platforms(name, tc, config.build_dir).each { |pf| pfs.push(pf) }
      end
      pfs.each do |pf|
        scratch = pf.scratch
        out_dir = File.join(native_dir, pf.rid)
        Util.mkdir_p(out_dir)
        flags = pf.compile_flags(info) + ["-I" + Util.shq(config.build_dir), "-I" + Util.shq(native_dir)]
        objs = []
        srcs = [core_c, shim_c]
        pf_exports = exports
        if jni_c != "" && Generator::Kotlin.jni_platform?(pf.rid)
          srcs = srcs + [jni_c]
          pf_exports = exports + Generator::Kotlin.jni_exports(config, model)
        end
        srcs.each do |src|
          obj = File.join(scratch, File.basename(src, ".c") + ".o")
          # コンパイラは make の CC と同じく、引数を含むコマンドとして扱う（ccache cc なども使える）
          f = flags
          f = flags + Generator::Kotlin.jni_cflags(pf.rid, scratch) if src == jni_c
          cmd = pf.cc + " -c " + f.join(" ") + " " + Util.shq(src) + " -o " + Util.shq(obj)
          raise Error, "#{File.basename(src)} の #{pf.rid} 向けコンパイルに失敗しました" unless Util.run(cmd, true)
          objs.push(obj)
        end
        outs.concat(pf.link(lib, objs + pf.runtime_inputs(info), info, pf_exports, out_dir, scratch))
      end
      outs
    end
  end
end
