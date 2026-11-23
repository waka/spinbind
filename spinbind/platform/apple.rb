# macOS と iOS で共通のビルドの部品。
#
# - 公開シンボルは spb_<lib>_* だけにする（-exported_symbols_list。Mach-O の C のシンボルは先頭に _ が付く）
# - 静的ライブラリは、ランタイムごと ld -r で 1 つの再配置可能オブジェクトにまとめ、公開するもの以外を
#   ローカルにする（Linux の objcopy --keep-global-symbols に当たる。ld -r は -exported_symbols_list に無い
#   シンボルを private extern にし、それをローカルにする）。複数の Spinel 製ライブラリを 1 つのアプリに
#   静的リンクしてもランタイムのシンボルが衝突しない
module Spinbind
  module Platform
    module Apple
      # 公開するシンボルの一覧を書いて、そのパスを返す
      def self.exports_file(exports, scratch)
        syms = File.join(scratch, "exports.txt")
        File.write(syms, exports.map { |e| "_" + e }.join("\n") + "\n")
        syms
      end

      # 静的ライブラリ（lib<lib>.a）を作って、そのパスを返す。cc はコンパイラ（clang）のコマンドで、ld -r を
      # その経由で呼ぶ（-target などの指定から CPU とプラットフォームが決まる。-r ではシステムライブラリはつながない）。
      # what は失敗したときのメッセージに入れる名前
      def self.static_lib(cc, lib, objs, syms, out_dir, scratch, what)
        static = File.join(out_dir, "lib" + lib + ".a")
        combined = File.join(scratch, "combined.o")
        [
          cc + " -r -nostdlib -o " + Util.shq(combined) + " " + objs.map { |o| Util.shq(o) }.join(" ") +
            " -Wl,-exported_symbols_list," + Util.shq(syms),
          "rm -f " + Util.shq(static) + " && xcrun ar rcs " + Util.shq(static) + " " + Util.shq(combined)
        ].each do |c|
          raise Error, "#{what}の静的ライブラリの作成に失敗しました" unless Util.run(c, true)
        end
        static
      end
    end
  end
end
