# ネイティブライブラリ（共有 / 静的）をビルドする。
#
# コンパイルに必要なフラグは `spinel --print-build -c` が出す材料（cflag / include /
# define / link / runtime / lib）をそのまま使い、ランタイムと同梱パッケージの
# オブジェクトだけ位置独立（PIC）版に差し替える。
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
    # 非 PIC のアーカイブ / オブジェクトのパスを PIC 版に変える（foo.a -> foo_pic.a）
    def self.pic_path(path)
      dot = path.rindex(".")
      return path + "_pic" if dot.nil?
      path[0, dot] + "_pic" + path[dot, path.length - dot]
    end

    def self.build(config, tc, model, info, core_c, platform)
      if info.defines.include?("-DSP_THREADS")
        raise Error, "スレッドを使うコアにはまだ対応していません（Thread / Mutex などを使わない形にしてください）"
      end
      raise Error, "spinel のビルド情報にランタイムがありません" if info.runtime == ""
      runtime = pic_path(info.runtime)
      unless File.exist?(runtime)
        raise Error, "#{runtime} がありません。Spinel のソースで `make runtime-pic` を実行してください"
      end
      links = info.links.map do |l|
        pl = pic_path(l)
        unless File.exist?(pl)
          raise Error, "#{l} の位置独立版 #{pl} がありません（Spinel 同梱パッケージなら `make runtime-pic` で作られます。spin パッケージが同梱する C にはまだ対応していません）"
        end
        pl
      end

      cc = ENV["CC"].to_s == "" ? "cc" : ENV["CC"].to_s
      scratch = config.build_dir
      native_dir = File.join(config.out_dir, "native")
      Util.mkdir_p(native_dir)
      lib = config.lib_name

      # 公開ヘッダと shim の C を書き出す
      core_h = File.basename(core_c, ".c") + ".h"
      File.write(File.join(native_dir, lib + ".h"), GenShim.header(lib, model))
      shim_c = File.join(scratch, lib + "_shim.c")
      File.write(shim_c, GenShim.source(lib, model, core_h))

      flags = ["-O2"] + platform.compile_flags + info.cflags + info.defines +
              info.includes.map { |i| "-I" + Util.shq(i) } +
              ["-I" + Util.shq(scratch), "-I" + Util.shq(native_dir)]
      core_o = File.join(scratch, lib + "_core.o")
      shim_o = File.join(scratch, lib + "_shim.o")
      [[core_c, core_o], [shim_c, shim_o]].each do |src, obj|
        cmd = cc + " -c " + flags.join(" ") + " " + Util.shq(src) + " -o " + Util.shq(obj)
        raise Error, "#{File.basename(src)} のコンパイルに失敗しました" unless Util.run(cmd, true)
      end

      objs = [core_o, shim_o] + links + [runtime]
      prefix = "spb_" + lib + "_"
      shared = File.join(native_dir, platform.shared_lib_name(lib))
      cmd = platform.shared_link_cmd(cc, shared, objs, info.libs, prefix, scratch)
      raise Error, "共有ライブラリのリンクに失敗しました" unless Util.run(cmd, true)

      symbols = model.entries.map { |e| Names.shim_func(lib, e) } + [prefix + "free", prefix + "error_free"]
      static = File.join(native_dir, platform.static_lib_name(lib))
      platform.static_lib_cmds(cc, static, objs, prefix, symbols, scratch).each do |c|
        raise Error, "静的ライブラリの作成に失敗しました" unless Util.run(c, true)
      end

      # 静的リンクする側が追加でリンクすべきシステムライブラリ（1 行 1 フラグ）
      File.write(File.join(native_dir, lib + ".libs"), info.libs.join("\n") + "\n")
      [shared, static]
    end
  end
end
