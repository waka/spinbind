# spinbind 用の Spinel ランタイムを、Spinel のソースからビルドしてキャッシュする
# （Windows は Linux から mingw-w64 で、iOS は macOS から Xcode の clang でクロスビルド。macOS は -fno-common を付けて作り直す）。
#
# - Spinel のソースは、作業ツリーの未コミットの変更も含めたスナップショット（git stash create）を作業ディレクトリへ
#   展開し、`make CC=<コンパイラ> lib/<ランタイム>...` でビルドする（作業ツリーは変更しない）
# - キャッシュは <XDG_CACHE_HOME>/spinbind/spinel-<kind>/<ツリーの先頭 16 文字>-<key>/。lib/ だけ残す
# - 同時に走る spinbind（別のコアや CI）と壊し合わないよう、スナップショットとビルドはロックを取って 1 つずつにし、
#   作業用のディレクトリはプロセスごとに分ける。完了の印（.complete）は最後に置き、置き終えたものだけを使う
module Spinbind
  module Platform
    class CrossRuntime
      # 同じ kind・同じ key のキャッシュは新しい順にこの数だけ残す（1 つ 20 MB 前後。ブランチを行き来しても作り直さずに済むよう、少し余分に残す）
      CACHE_KEEP = 3

      # kind はキャッシュのディレクトリ名（spinel-<kind>）と表示に、key はコンパイラやビルド方法の違いを表す名前に使う
      def initialize(tc, scratch, kind, label, key)
        @tc = tc
        @scratch = scratch
        @kind = kind
        @label = label
        @key = key
      end

      # ランタイムを用意して、そのディレクトリ（lib/ を含む）を返す。
      # cc は make に渡すコンパイラ（@LIB@ は展開したソースの lib/ に置き換える）。files は lib/ に置くファイル（名前 => 中身）。
      # legacy はもう使わないキャッシュの key（同じ名前の長さのものを消す。無ければ ""）
      def build(cc, files, runtimes, legacy)
        src = File.expand_path("..", @tc.runtime_dir)
        unless File.exist?(File.join(src, "Makefile")) && File.directory?(File.join(src, ".git"))
          raise Error, "#{@label}用ランタイムを作るための Spinel のソース（git リポジトリ）が見つかりません（#{src}）"
        end
        cache = ENV["XDG_CACHE_HOME"].to_s
        cache = File.join(ENV["HOME"].to_s, ".cache") if cache == ""
        # 作業ツリーの未コミットの変更も含めたスナップショット（変更が無ければ空を出力する）。
        # git stash create は Spinel のリポジトリの index のロックを取るので、同時に走る spinbind と取り合わないよう 1 つずつ実行する。
        # 失敗したら HEAD で代わりにしない（未コミットの変更を含まないランタイムになってしまう）
        Util.mkdir_p(File.join(cache, "spinbind"))
        lock = File.join(cache, "spinbind", "spinel-stash.lock")
        # 先に index のファイルの情報を更新する。CI のキャッシュから戻したリポジトリのように、ファイルの時刻が index と食い違っていると、
        # 最初の git stash create が何も出さずに失敗する（終了コード 1）。更新は、変更のあるファイルがあると 1 を返すので結果は見ない
        git = "git -C " + Util.shq(src)
        commit = Util.capture(Util.locked(lock, "sh -c " + Util.shq(git + " update-index -q --refresh > /dev/null 2>&1; " + git + " stash create")), @scratch)
        raise Error, "Spinel のソースのスナップショットを作れませんでした（git -C #{src} stash create）" if commit.nil?
        commit = "HEAD" if commit == ""
        tree = Util.capture("git -C " + Util.shq(src) + " rev-parse " + Util.shq(commit + "^{tree}"), @scratch)
        raise Error, "Spinel のソースのリビジョンを取得できませんでした" if tree.nil? || tree == ""
        dir = File.join(cache, "spinbind", "spinel-" + @kind, tree[0, 16] + "-" + @key)
        # 完了の印の無いもの（ビルドの途中で止まったもの、ランタイムの足りない古いもの）は作り直す
        return dir if ready?(dir, runtimes)

        Util.mkdir_p(File.dirname(dir))
        puts "spinbind: #{@label}用の Spinel ランタイムを用意します（初回のみ。ほかのプロセスがビルド中なら終わるのを待ちます）: #{dir}"
        tmp = dir + ".tmp." + Process.pid.to_s
        tmp_lib = File.join(tmp, "lib")
        log = File.join(@scratch, "spinel-#{@kind}-build.log")
        lines = [
          "set -e",
          # ロックを待っている間に、ほかのプロセスが作り終えていればそれを使う
          "[ -f " + Util.shq(File.join(dir, ".complete")) + " ] && exit 0",
          "rm -rf " + Util.shq(tmp) + " && mkdir -p " + Util.shq(tmp),
          "git -C " + Util.shq(src) + " archive " + Util.shq(commit) + " > " + Util.shq(tmp + ".tar"),
          "tar -x -C " + Util.shq(tmp) + " -f " + Util.shq(tmp + ".tar") + " && rm -f " + Util.shq(tmp + ".tar"),
        ]
        # name はサブディレクトリを含んでよい（netinet/tcp_fsm.h など）
        files.each do |name, body|
          f = File.join(@scratch, name.gsub("/", "__"))
          File.write(f, body)
          dest = File.join(tmp_lib, name)
          lines.push("mkdir -p " + Util.shq(File.dirname(dest)) + " && cp " + Util.shq(f) + " " + Util.shq(dest))
        end
        # -k: 失敗しても続けて、コンパイルできないファイルをまとめてログに出す（CI の 1 回の実行でなるべく多く分かるように）
        lines.push("make -C " + Util.shq(tmp) + " -k -j4 NO_CCACHE=1 CC=" + Util.shq(cc.gsub("@LIB@", Util.shq(tmp_lib))) +
                   " " + runtimes.map { |r| "lib/" + r }.join(" ") + " > " + Util.shq(log) + " 2>&1")
        # 使うのはランタイムのアーカイブとヘッダ（lib/）だけなので、それ以外は消して容量を抑える
        lines.push("find " + Util.shq(tmp) + " -mindepth 1 -maxdepth 1 ! -name lib -exec rm -rf {} +")
        lines.push("touch " + Util.shq(File.join(tmp, ".complete")))
        lines.push("rm -rf " + Util.shq(dir) + " && mv " + Util.shq(tmp) + " " + Util.shq(dir))
        script = File.join(@scratch, "spinel-#{@kind}-build.sh")
        File.write(script, lines.join("\n") + "\n")
        unless Util.run(Util.locked(File.join(File.dirname(dir), ".lock"), "sh " + Util.shq(script)), true)
          Util.run("rm -rf " + Util.shq(tmp) + " " + Util.shq(tmp + ".tar"), true)
          # CI のログだけで原因が分かるよう、ビルドのログのエラーの行と末尾を出す
          if File.exist?(log)
            Util.run("grep -E 'error:' " + Util.shq(log) + " | sort -u | head -60 >&2", false)
            Util.run("tail -20 " + Util.shq(log) + " >&2", false)
          end
          raise Error, "#{@label}用ランタイムのビルドに失敗しました（ログ: #{log}）"
        end
        prune(dir, legacy)
        dir
      end

      # キャッシュはビルドを最後まで終えた印（.complete）があり、ランタイムが揃っているものだけを使う
      def ready?(dir, runtimes)
        File.exist?(File.join(dir, ".complete")) && runtimes.all? { |r| File.exist?(File.join(dir, "lib", r)) }
      end

      # 名前は "<ツリーの先頭 16 文字>-<key>"。key が完全に一致するものだけを対象にする
      # （末尾の一致だと、key が別のものの末尾と重なるときに消しすぎる）。この名前のディレクトリは
      # どれもビルドを終えてから mv したもの（作業中は .tmp.<pid>）なので、印の無い古い版のキャッシュも消してよい
      def prune(dir, legacy)
        parent = File.dirname(dir)
        name = File.basename(dir)
        suffix = name[16, name.length - 16]
        if legacy != ""
          Dir.children(parent).each do |c|
            if c.length == 17 + legacy.length && c[16, c.length - 16] == "-" + legacy && File.directory?(File.join(parent, c))
              Util.run("rm -rf " + Util.shq(File.join(parent, c)), true)
            end
          end
        end
        olds = Dir.children(parent).select do |c|
          c != name && c.length == name.length && c[16, c.length - 16] == suffix && File.directory?(File.join(parent, c))
        end
        olds = olds.sort_by { |c| -File.mtime(File.join(parent, c)).to_i }
        olds.drop(CACHE_KEEP - 1).each do |c|
          Util.run("rm -rf " + Util.shq(File.join(parent, c)), true)
        end
      end
    end
  end
end
