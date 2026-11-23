# macOS 向けのネイティブビルド規則（macOS の上でだけビルドできる。Linux からのクロスビルドはしない）。
#
# - 共有ライブラリは lib<lib>.dylib。install_name は @rpath/lib<lib>.dylib にして、
#   使う側（C# の出力ディレクトリ、アプリのバンドルなど）が置き場所を決められるようにする
# - 公開シンボルは spb_<lib>_* だけにする（-exported_symbols_list。Mach-O の C のシンボルは先頭に _ が付く）
# - 静的ライブラリは、ランタイムごと ld -r で 1 つの再配置可能オブジェクトにまとめ、公開するもの以外を
#   ローカルにする（Linux の objcopy --keep-global-symbols に当たる。ld -r は -exported_symbols_list に無い
#   シンボルを private extern にし、それをローカルにする）。複数の Spinel 製ライブラリを 1 つのアプリに
#   静的リンクしてもランタイムのシンボルが衝突しない
# - そのため、生成 C・shim・ランタイムのすべてを -fno-common でコンパイルする。Apple の clang は C の仮定義
#   （初期値の無いグローバル変数。spinel_rt.h が生成 C に置く _sp_proc_blk、ランタイムの _sp_class_name_fn など）を
#   common シンボルにし、common は ld -r の -exported_symbols_list で隠れない（Apple の新しいリンカには、common を
#   実体にする ld -r -d も無い）。公開されたままだと、2 つの Spinel 製ライブラリを静的リンクしたときに黙って共有される。
#   ユーザーが make runtime-pic で作ったランタイムは -fno-common ではないので、Spinel のソースから -fno-common で
#   ビルドし直してキャッシュする（CrossRuntime。Windows・iOS と同じ仕組み）
module Spinbind
  module Platform
    class Macos
      RUNTIMES = ["libspinel_rt_pic.a", "libspinel_rt_mt_pic.a"]

      def initialize(tc, scratch)
        @tc = tc
        @scratch = scratch
        @rid = "osx-" + Util.arch(scratch)
        @spinel_dir = ""
      end

      # 作業ディレクトリ（オブジェクトなどの中間生成物を置く）
      def scratch
        @scratch
      end

      # 出力先ディレクトリ名（.NET の RID と同じ表記）
      def rid
        @rid
      end

      def cc
        ENV["CC"].to_s == "" ? "cc" : ENV["CC"].to_s
      end

      # spinel --print-build の材料から、コンパイルフラグを作る。公開シンボル以外は隠す。
      # -ftls-model=initial-exec は Linux と同じ理由で外す（dlopen されるライブラリには使えない）。-fno-common は冒頭のコメント
      def compile_flags(info)
        cflags = info.cflags.reject { |f| f.start_with?("-ftls-model=") }
        ["-O2", "-fPIC", "-fvisibility=hidden", "-fno-common"] + cflags + info.defines +
          info.includes.map { |i| "-I" + Util.shq(i) }
      end

      # -fno-common でビルドし直した PIC 版ランタイムと、同梱パッケージのオブジェクト（Linux と同じく make runtime-pic が作る _pic.o。
      # こちらは作り直さないので、パッケージの C に仮定義があれば公開されたままになる）
      def runtime_inputs(info)
        raise Error, "spinel のビルド情報にランタイムがありません" if info.runtime == ""
        name = info.defines.include?("-DSP_THREADS") ? "libspinel_rt_mt_pic.a" : "libspinel_rt_pic.a"
        runtime = File.join(runtime_dir, "lib", name)
        err = Native.carried_c_error(info.links, @rid)
        raise err unless err.nil?
        links = info.links.map do |l|
          pl = Native.pic_path(l)
          unless File.exist?(pl)
            raise Error, "#{l} の位置独立版 #{pl} がありません（Spinel 同梱のパッケージなら、Spinel のソースで `make runtime-pic` を実行すると作られます）"
          end
          pl
        end
        links + [runtime]
      end

      # -fno-common でビルドした Spinel のランタイムのディレクトリ（初回だけビルドしてキャッシュする）。
      # key の末尾の nc1 はビルド方法の版（指定を変えたら上げる）
      def runtime_dir
        if @spinel_dir == ""
          cr = CrossRuntime.new(@tc, @scratch, "macos", "macOS ", @rid + "-nc1")
          @spinel_dir = cr.build(cc + " -fno-common", {}, RUNTIMES, "")
        end
        @spinel_dir
      end

      # 共有ライブラリと静的ライブラリを作る。作ったファイルのパスを返す
      def link(lib, objs, info, exports, out_dir, scratch)
        syms = File.join(scratch, "exports.txt")
        File.write(syms, exports.map { |e| "_" + e }.join("\n") + "\n")

        # 共有ライブラリ。未解決シンボルはリンク時に検出する（macOS の ld の既定で、-undefined error）
        shared = File.join(out_dir, "lib" + lib + ".dylib")
        cmd = cc + " -dynamiclib -o " + Util.shq(shared) + " " + objs.map { |o| Util.shq(o) }.join(" ") + " " +
              info.libs.join(" ") + " -install_name @rpath/lib" + lib + ".dylib" +
              " -Wl,-exported_symbols_list," + Util.shq(syms)
        raise Error, "共有ライブラリのリンクに失敗しました" unless Util.run(cmd, true)

        # 静的ライブラリ
        static = File.join(out_dir, "lib" + lib + ".a")
        combined = File.join(scratch, "combined.o")
        [
          "ld -r -o " + Util.shq(combined) + " " + objs.map { |o| Util.shq(o) }.join(" ") +
            " -exported_symbols_list " + Util.shq(syms),
          "rm -f " + Util.shq(static) + " && ar rcs " + Util.shq(static) + " " + Util.shq(combined)
        ].each do |c|
          raise Error, "静的ライブラリの作成に失敗しました" unless Util.run(c, true)
        end

        # 静的リンクする側が追加でリンクすべきシステムライブラリ（1 行 1 フラグ）
        File.write(File.join(out_dir, lib + ".libs"), info.libs.join("\n") + "\n")
        [shared, static]
      end
    end
  end
end
