# macOS 向けのネイティブビルド規則（macOS の上でだけビルドできる。Linux からのクロスビルドはしない）。
#
# - 共有ライブラリは lib<lib>.dylib。install_name は @rpath/lib<lib>.dylib にして、
#   使う側（C# の出力ディレクトリ、アプリのバンドルなど）が置き場所を決められるようにする
# - 公開シンボルは spb_<lib>_* だけにする（-exported_symbols_list。Mach-O の C のシンボルは先頭に _ が付く）
# - 静的ライブラリは、ランタイムごと ld -r で 1 つの再配置可能オブジェクトにまとめ、公開するもの以外を
#   ローカルにする（Linux の objcopy --keep-global-symbols に当たる。ld -r は -exported_symbols_list に無い
#   シンボルを private extern にし、それをローカルにする）。複数の Spinel 製ライブラリを 1 つのアプリに
#   静的リンクしてもランタイムのシンボルが衝突しない
module Spinbind
  module Platform
    class Macos
      def initialize(scratch)
        @scratch = scratch
        @rid = "osx-" + Util.arch(scratch)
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
      # -ftls-model=initial-exec は Linux と同じ理由で外す（dlopen されるライブラリには使えない）。
      # -fno-common: C の仮定義（spinel_rt.h が生成 C に置く _sp_proc_blk など）を common シンボルにしない。common のままだと
      # ld -r の -exported_symbols_list で隠れずに公開され、2 つの Spinel 製ライブラリを静的リンクしたとき黙って共有されてしまう
      # （Apple の新しいリンカには、common を実体にする ld -r -d が無い）
      def compile_flags(info)
        cflags = info.cflags.reject { |f| f.start_with?("-ftls-model=") }
        ["-O2", "-fPIC", "-fvisibility=hidden", "-fno-common"] + cflags + info.defines +
          info.includes.map { |i| "-I" + Util.shq(i) }
      end

      # PIC 版ランタイムと同梱パッケージのオブジェクト（Linux と同じ）
      def runtime_inputs(info)
        raise Error, "spinel のビルド情報にランタイムがありません" if info.runtime == ""
        runtime = Native.pic_path(info.runtime)
        unless File.exist?(runtime)
          raise Error, "#{runtime} がありません。Spinel のソースで `make runtime-pic` を実行してください"
        end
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
