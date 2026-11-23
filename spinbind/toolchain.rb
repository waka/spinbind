# spinel 本体と PIC ランタイムの場所を探す。
#
# spinel:     SPINEL_PATH（実行ファイルか、それを含むディレクトリ）→ PATH
# ランタイム: SPINEL_HDR_DIR → spinel の位置からたどる（spin と同じ規則）
module Spinbind
  class Toolchain
    attr_reader :spinel, :spin, :runtime_dir

    def self.detect
      Toolchain.new(find_spinel)
    end

    def self.find_spinel
      env = ENV["SPINEL_PATH"].to_s
      if env != ""
        cands = File.directory?(env) ? [File.join(env, "spinel"), File.join(env, "bin", "spinel")] : [env]
        cands.each do |c|
          next unless File.file?(c) && File.executable?(c)
          # シンボリックリンクは実体の場所に解決する（spin やランタイムを実体の隣から探すため）
          return File.symlink?(c) ? File.realpath(c) : File.expand_path(c)
        end
        raise Error, "SPINEL_PATH=#{env} に spinel の実行ファイルが見つかりません"
      end
      found = Util.which("spinel")
      if found == ""
        raise Error, "spinel が見つかりません。PATH に通すか、SPINEL_PATH に spinel の実行ファイル（またはそのディレクトリ）を指定してください"
      end
      found = File.realpath(found) if File.symlink?(found)
      File.expand_path(found)
    end

    def initialize(spinel)
      @spinel = spinel
      @spin = find_spin
      @runtime_dir = find_runtime_dir
    end

    # プロジェクトの依存関係から決まる spinel のフラグ（-I など）を `spin flags` で得る。
    # spin は空白で区切った語の並びで出力する（Makefile の $(shell spin flags) と同じく、空白を含むパスには対応しない）。
    # 依存パッケージから来る値なので、語ごとに引用してからコマンドに入れる（シェルの記号を解釈させない）
    def spin_flags(root, scratch)
      tmp = File.join(scratch, "spin_flags.txt")
      cmd = "cd " + Util.shq(root) + " && " + Util.shq(@spin) + " flags > " + Util.shq(tmp)
      raise Error, "`spin flags` に失敗しました（spin.toml の依存関係を確認してください）" unless Util.run(cmd, false)
      out = File.read(tmp).strip
      File.delete(tmp)
      Util.shq_all(out.split(" ").reject { |w| w == "" }).join(" ")
    end

    # Spinel を更新した後に再ビルドを忘れていないか。ランタイムのヘッダ（spinel_rt.h）より古い
    # spinel / PIC ランタイムのパスを返す。インストール時のコピー順のずれは許す（60 秒）
    def stale_parts
      return [] if @runtime_dir == ""
      hdr = File.join(@runtime_dir, "spinel_rt.h")
      limit = File.mtime(hdr).to_i - 60
      parts = [@spinel] + ["libspinel_rt_pic.a", "libspinel_rt_mt_pic.a"].map { |a| File.join(@runtime_dir, a) }
      parts.select { |p| File.exist?(p) && File.mtime(p).to_i < limit }
    end

    # PIC ランタイムのアーカイブ。ステップ 2（ネイティブビルド）で使う
    def runtime_pic_lib
      raise Error, "Spinel のランタイムが見つかりません。SPINEL_HDR_DIR にランタイムの lib ディレクトリを指定してください" if @runtime_dir == ""
      a = File.join(@runtime_dir, "libspinel_rt_pic.a")
      raise Error, "#{a} がありません。Spinel のソースで `make runtime-pic` を実行してください" unless File.exist?(a)
      a
    end

    private

    # spin は spinel と同じ場所にあるものを優先し、無ければ PATH から探す
    def find_spin
      sib = File.join(File.dirname(@spinel), "spin")
      return sib if File.file?(sib) && File.executable?(sib)
      found = Util.which("spin")
      raise Error, "spin が見つかりません（spinel と同じディレクトリか PATH に置いてください）" if found == ""
      found
    end

    def find_runtime_dir
      env = ENV["SPINEL_HDR_DIR"].to_s
      return env if env != "" && File.exist?(File.join(env, "spinel_rt.h"))
      d = File.dirname(@spinel)
      up = File.expand_path("..", d)
      [File.join(d, "lib"), File.join(up, "lib"), File.join(up, "lib/spinel/lib")].each do |c|
        return c if File.exist?(File.join(c, "spinel_rt.h"))
      end
      ""
    end
  end
end
