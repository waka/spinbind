# Linux 向けのネイティブビルド規則。macOS / Windows はこれと同じメソッドを持つ別ファイルで足す。
module Spinbind
  module Platform
    class Linux
      def name
        "linux"
      end

      def shared_lib_name(lib)
        "lib" + lib + ".so"
      end

      def static_lib_name(lib)
        "lib" + lib + ".a"
      end

      # コンパイル時に足すフラグ。公開シンボル以外は隠す
      def compile_flags
        ["-fPIC", "-fvisibility=hidden"]
      end

      # 共有ライブラリのリンク。公開は spb_<lib>_* だけにする（version script）。
      # -z defs で未解決シンボルをリンク時に検出する（dlopen 時に初めて失敗するのを防ぐ）
      def shared_link_cmd(cc, out, objs, libs, export_prefix, scratch)
        vs = File.join(scratch, "exports.map")
        File.write(vs, "{\n  global: #{export_prefix}*;\n  local: *;\n};\n")
        cc + " -shared -o " + Util.shq(out) + " " + objs.map { |o| Util.shq(o) }.join(" ") + " " +
          libs.join(" ") + " -Wl,--version-script=" + Util.shq(vs) + " -Wl,--exclude-libs,ALL -Wl,-z,defs"
      end

      # 静的ライブラリ。ランタイムごと 1 つの再配置可能オブジェクトにまとめ、
      # spb_<lib>_* 以外のシンボルをローカル化する。これで複数の Spinel 製ライブラリを
      # 1 つのバイナリに静的リンクしてもランタイムのシンボルが衝突しない
      def static_lib_cmds(cc, out, objs, export_prefix, symbols, scratch)
        combined = File.join(scratch, "combined.o")
        keep = File.join(scratch, "keep.txt")
        File.write(keep, symbols.select { |s| s.start_with?(export_prefix) }.join("\n") + "\n")
        [
          cc + " -r -nostdlib -o " + Util.shq(combined) + " " + objs.map { |o| Util.shq(o) }.join(" "),
          "objcopy --keep-global-symbols=" + Util.shq(keep) + " " + Util.shq(combined),
          "rm -f " + Util.shq(out) + " && ar rcs " + Util.shq(out) + " " + Util.shq(combined)
        ]
      end
    end
  end
end
