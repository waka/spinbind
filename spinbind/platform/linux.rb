# Linux 向けのネイティブビルド規則。
# プラットフォームごとのクラスは同じメソッド（rid / cc / compile_flags / link）を持ち、
# Native.build がそれを順に呼ぶ。
module Spinbind
  module Platform
    class Linux
      def initialize(scratch)
        @scratch = scratch
        @rid = "linux-" + Util.arch(scratch)
      end

      # 作業ディレクトリ（オブジェクトなどの中間生成物を置く）
      def scratch
        @scratch
      end

      # 出力先ディレクトリ名（.NET の RID と同じ表記）
      def rid
        @rid
      end

      # make の CC と同じく、引数を含むコマンドとして扱う（"ccache cc" なども使える。空白を含むパスは使えない）
      def cc
        ENV["CC"].to_s == "" ? "cc" : ENV["CC"].to_s
      end

      # spinel --print-build の材料から、コンパイルフラグを作る。公開シンボル以外は隠す。
      # --print-build は実行ファイル向けの材料なので、スレッドを使うコアに付く
      # -ftls-model=initial-exec は外す。この指定の .so は dlopen（C# など）で読み込むと
      # ランタイムのスレッドローカル状態（1 スレッドあたり約 600 KB）を static TLS に置けず失敗する。
      # libspinel_rt_mt_pic.a も同じ理由でこの指定なしでビルドされている（Spinel の docs/spin.md）
      def compile_flags(info)
        cflags = info.cflags.reject { |f| f.start_with?("-ftls-model=") }
        ["-O2", "-fPIC", "-fvisibility=hidden"] + cflags + info.defines +
          info.includes.map { |i| "-I" + Util.shq(i) }
      end

      # PIC 版ランタイムと同梱パッケージのオブジェクト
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
        # 共有ライブラリ: 公開は spb_<lib>_* だけにする（version script）。
        # -z defs で未解決シンボルをリンク時に検出する（dlopen 時に初めて失敗するのを防ぐ）
        shared = File.join(out_dir, "lib" + lib + ".so")
        # スレッドを使うコアは dlclose で外させない（-z nodelete）。shim のディスパッチスレッドとコアの Thread は
        # 止められないので、外すと解放されたコードの上で動き続けてしまう
        nodelete = info.defines.include?("-DSP_THREADS") ? " -Wl,-z,nodelete" : ""
        vs = File.join(scratch, "exports.map")
        File.write(vs, "{\n  global:\n" + exports.map { |e| "    #{e};\n" }.join + "  local: *;\n};\n")
        cmd = cc + " -shared -o " + Util.shq(shared) + " " + objs.map { |o| Util.shq(o) }.join(" ") + " " +
              info.libs.join(" ") + " -Wl,--version-script=" + Util.shq(vs) + " -Wl,--exclude-libs,ALL -Wl,-z,defs" + nodelete
        raise Error, "共有ライブラリのリンクに失敗しました" unless Util.run(cmd, true)

        # 静的ライブラリ: ランタイムごと 1 つの再配置可能オブジェクトにまとめ、
        # spb_<lib>_* 以外をローカル化する。複数の Spinel 製ライブラリを 1 つのバイナリに
        # 静的リンクしてもランタイムのシンボルが衝突しない
        static = File.join(out_dir, "lib" + lib + ".a")
        combined = File.join(scratch, "combined.o")
        keep = File.join(scratch, "keep.txt")
        File.write(keep, exports.join("\n") + "\n")
        [
          cc + " -r -nostdlib -o " + Util.shq(combined) + " " + objs.map { |o| Util.shq(o) }.join(" "),
          "objcopy --keep-global-symbols=" + Util.shq(keep) + " " + Util.shq(combined),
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
