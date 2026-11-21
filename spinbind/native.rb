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
    PLATFORMS = ["linux", "windows"]

    # 非 PIC のアーカイブ / オブジェクトのパスを PIC 版に変える（foo.a -> foo_pic.a）
    def self.pic_path(path)
      dot = path.rindex(".")
      return path + "_pic" if dot.nil?
      path[0, dot] + "_pic" + path[dot, path.length - dot]
    end

    def self.platform(name, tc, scratch)
      return Platform::Linux.new(scratch) if name == "linux"
      return Platform::Windows.new(tc, scratch) if name == "windows"
      raise Error, "[spinbind] platforms の未知の値です: #{name}（#{PLATFORMS.join(" / ")}）"
    end

    # 公開ヘッダを書き、各プラットフォームのライブラリを作る。作ったファイルのパスを返す
    def self.build(config, tc, model, info, core_c)
      # スレッドを使うコア（-DSP_THREADS）は、shim がディスパッチスレッド方式になる（C のプリプロセッサで切り替わる）。
      # ランタイムの mt 版は各プラットフォームの runtime_inputs が選ぶ
      lib = config.lib_name
      native_dir = File.join(config.out_dir, "native")
      Util.mkdir_p(native_dir)
      header = File.join(native_dir, lib + ".h")
      File.write(header, GenShim.header(lib, model))
      shim_c = File.join(config.build_dir, lib + "_shim.c")
      File.write(shim_c, GenShim.source(lib, model, File.basename(core_c, ".c") + ".h"))
      exports = model.entries.map { |e| Names.shim_func(lib, e) } +
                ["spb_#{lib}_free", "spb_#{lib}_alloc", "spb_#{lib}_error_free", "spb_#{lib}_retain", "spb_#{lib}_release"]
      exports += ["spb_#{lib}_class_of", "spb_#{lib}_is_a"] unless model.classes.empty?

      outs = [header]
      config.platforms.each do |name|
        scratch = File.join(config.build_dir, name)
        Util.mkdir_p(scratch)
        pf = platform(name, tc, scratch)
        out_dir = File.join(native_dir, pf.rid)
        Util.mkdir_p(out_dir)
        flags = pf.compile_flags(info) + ["-I" + Util.shq(config.build_dir), "-I" + Util.shq(native_dir)]
        objs = []
        [core_c, shim_c].each do |src|
          obj = File.join(scratch, File.basename(src, ".c") + ".o")
          # コンパイラは make の CC と同じく、引数を含むコマンドとして扱う（ccache cc なども使える）
          cmd = pf.cc + " -c " + flags.join(" ") + " " + Util.shq(src) + " -o " + Util.shq(obj)
          raise Error, "#{File.basename(src)} の #{pf.rid} 向けコンパイルに失敗しました" unless Util.run(cmd, true)
          objs.push(obj)
        end
        outs.concat(pf.link(lib, objs + pf.runtime_inputs(info), info, exports, out_dir, scratch))
      end
      outs
    end
  end
end
