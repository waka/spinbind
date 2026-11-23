# 共通ユーティリティ: エラー型、シェル引用、外部コマンド実行、PATH 探索。
module Spinbind
  # spinbind が利用者に向けて報告するエラー。CLI で捕まえてメッセージだけ表示する。
  class Error < StandardError
  end

  module Util
    # シェルに渡す文字列を単一引用符で囲む
    def self.shq(s)
      "'" + s.gsub("'", "'\\\\''") + "'"
    end

    # コマンドを実行し、成功したかを返す。quiet なら標準出力を捨てる（標準エラーは残す）
    def self.run(cmd, quiet)
      $stderr.puts "+ " + cmd if ENV["SPINBIND_VERBOSE"].to_s != ""
      system(quiet ? cmd + " > /dev/null" : cmd)
    end

    # コマンドを実行し、成功したかを返す。標準エラーは進捗表示（"Wrote ..."）だけ
    # 取り除いて表示する（警告やエラーは残す）。標準出力の扱いは cmd 側でリダイレクトする
    def self.run_filtered(cmd, scratch)
      tmp = File.join(scratch, "stderr.txt")
      ok = run(cmd + " 2> " + shq(tmp), false)
      if File.exist?(tmp)
        File.read(tmp).split("\n").each do |line|
          next if line.start_with?("Wrote ")
          # オーバーライドしたメソッドの戻り値は、関連するクラスどうしで 1 つの表し方にそろえられる（注釈は適用されない）。
          # そろえた結果が注釈と食い違えば spinbind が C の型でメソッド名付きのエラーにするので、この警告は出さない
          next if line.include?("is overridden in a related class, whose calls share one return representation")
          $stderr.puts line
        end
        File.delete(tmp)
      end
      ok
    end

    # コマンドを実行して標準出力を文字列で返す（前後の空白は除く）。失敗したら nil
    def self.capture(cmd, scratch)
      tmp = File.join(scratch, "capture.txt")
      ok = run(cmd + " > " + shq(tmp), false)
      out = File.exist?(tmp) ? File.read(tmp).strip : ""
      File.delete(tmp) if File.exist?(tmp)
      ok ? out : nil
    end

    # .NET の RID 風のアーキテクチャ名（x64 / arm64）
    def self.arch(scratch)
      m = capture("uname -m", scratch).to_s
      return "arm64" if m == "aarch64" || m == "arm64"
      "x64"
    end

    # このプログラムが動いている OS（"linux" / "macos" / それ以外は uname -s の小文字）
    def self.host_os(scratch)
      s = capture("uname -s", scratch).to_s
      return "macos" if s == "Darwin"
      return "linux" if s == "Linux"
      s.downcase
    end

    # ロックファイル lock の排他ロックを取ってから cmd を実行するコマンドを作る（同時に走る spinbind どうしで 1 つずつにする）。
    # macOS には flock コマンドが無いので、perl の flock を使う。perl は子の終了を待つ間ロックを持ち続ける
    # （exec にしないのは、perl が 3 番以降のファイル記述子を exec で閉じ、ロックが外れるため）
    def self.locked(lock, cmd)
      return "flock " + shq(lock) + " " + cmd if which("flock") != ""
      "perl -MFcntl=:flock -e " +
        shq('open(my $f, ">>", shift) or die "$!\n"; flock($f, LOCK_EX) or die "$!\n"; system(@ARGV); exit($? == 0 ? 0 : 1)') +
        " " + shq(lock) + " " + cmd
    end

    # PATH 上の実行ファイルを探す。見つからなければ ""
    def self.which(name)
      ENV["PATH"].to_s.split(":", -1).each do |dir|
        dir = "." if dir == ""
        cand = File.join(dir, name)
        return cand if File.file?(cand) && File.executable?(cand)
      end
      ""
    end

    # dir から上へたどって spin.toml のあるディレクトリを探す。見つからなければ ""
    def self.find_root(dir)
      d = File.expand_path(dir)
      while true
        return d if File.exist?(File.join(d, "spin.toml"))
        up = File.expand_path("..", d)
        return "" if up == d
        d = up
      end
    end

    # ディレクトリを親ごと作る
    def self.mkdir_p(dir)
      return if File.directory?(dir)
      parent = File.dirname(dir)
      mkdir_p(parent) if parent != dir
      Dir.mkdir(dir) unless File.directory?(dir)
    end

    # snake_case / kebab-case を PascalCase にする
    def self.pascal(name)
      out = ""
      name.split(/[_\-]/).each do |w|
        out += w[0, 1].upcase + w[1, w.length - 1] if w.length > 0
      end
      out
    end
  end
end
