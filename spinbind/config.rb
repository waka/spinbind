# spin.toml の [spinbind] セクションを読み、既定値を補って検証する。
module Spinbind
  class Config
    TARGETS = ["rust", "csharp", "swift", "ruby", "kotlin"]
    # targets を書かなかったときに生成するもの
    DEFAULT_TARGETS = ["rust", "csharp"]
    # Rust の組み込みクレートと衝突する名前
    RUST_RESERVED = ["core", "std", "alloc", "proc_macro", "test"]
    KNOWN_KEYS = ["entry", "entries", "classes", "out", "targets", "lib", "platforms", "concurrent"]
    # concurrent = true のときの pool の Thread の数の上限
    CONCURRENT_DEFAULT = 64

    attr_reader :root, :package, :entry, :entries, :out_dir, :targets,
                :lib_name, :platforms, :rust_crate, :csharp_namespace, :classes, :swift_module,
                :version, :ruby_module, :ruby_gem, :concurrent, :kotlin_package

    def self.load(root)
      path = File.join(root, "spin.toml")
      raise Error, "#{path} が見つかりません" unless File.exist?(path)
      Config.new(root, Toml.parse(File.read(path)))
    end

    def initialize(root, toml)
      @root = root
      @package = toml.get("package", "name")
      raise Error, "spin.toml に [package] name がありません" if @package == ""
      # 生成するコード（gemspec の文字列リテラル、Rust のドキュメントなど）に入るので、書式を確かめる
      check_chars(@package, "[package] name", "_-")
      # 生成する gem の版（Ruby）。無ければ 0.0.0
      @version = str_or(toml.get("package", "version"), "0.0.0")
      check_chars(@version, "[package] version", ".+-")
      unless toml.table?("spinbind")
        raise Error, "spin.toml に [spinbind] セクションがありません（entries = [\"Mod.method\"] を書いてください）"
      end
      toml.keys("spinbind").each do |k|
        raise Error, "[spinbind] の未知のキーです: #{k}" unless KNOWN_KEYS.include?(k)
      end

      # 配列のキーを文字列で書いたり、その逆だったりすると、黙って空や既定値になってしまうので止める
      ["entries", "classes", "targets", "platforms"].each do |k|
        raise Error, "[spinbind] #{k} は配列で書いてください（例: #{k} = [\"...\"]）" if toml.scalar?("spinbind", k)
      end
      ["entry", "out", "lib"].each do |k|
        raise Error, "[spinbind] #{k} は文字列で書いてください（例: #{k} = \"...\"）" if toml.array?("spinbind", k)
      end

      @entry = str_or(toml.get("spinbind", "entry"), @package + ".rb")
      # クラス用に生成する Ruby が build/spinbind/ から require_relative するので、spin.toml からの相対パスにする
      raise Error, "[spinbind] entry は spin.toml からの相対パスで書いてください: #{@entry}" if @entry.start_with?("/")
      @entries = toml.get_array("spinbind", "entries")
      @entries.each { |e| check_entry(e) }
      # new と public インスタンスメソッドを公開するクラス
      @classes = toml.get_array("spinbind", "classes")
      @classes.each do |c|
        if c.include?("::") || !(c[0] >= "A" && c[0] <= "Z")
          raise Error, "[spinbind] classes の `#{c}` はトップレベルのクラス名で書いてください（ネストしたクラスは未対応です）"
        end
        # クラス名は生成する Ruby・C・Rust・C# の識別子とファイル名にそのまま入る
        check_ident(c, "[spinbind] classes")
      end
      if @entries.empty? && @classes.empty?
        raise Error, "[spinbind] entries も classes も空です（例: entries = [\"Hoge.add\"]、classes = [\"TodoList\"]）"
      end

      @out_dir = File.expand_path(str_or(toml.get("spinbind", "out"), "bindings"), root)
      @targets = toml.has?("spinbind", "targets") ? toml.get_array("spinbind", "targets") : DEFAULT_TARGETS.dup
      @targets.each do |t|
        raise Error, "[spinbind] targets の未知の値です: #{t}（#{TARGETS.join(" / ")}）" unless TARGETS.include?(t)
      end

      # ネイティブライブラリを作るプラットフォーム（既定は linux。windows は Linux から mingw-w64 でクロスビルド。
      # macos は macOS の上で。ios は macOS の上で実機用とシミュレーター用を、android は Linux か macOS の上で実機用とエミュレーター用をクロスビルド）
      @platforms = toml.has?("spinbind", "platforms") ? toml.get_array("spinbind", "platforms") : ["linux"]
      @platforms.each do |pf|
        raise Error, "[spinbind] platforms の未知の値です: #{pf}（#{Native::PLATFORMS.join(" / ")}）" unless Native::PLATFORMS.include?(pf)
      end

      # ホストからの呼び出しを並行に実行するか（0 なら 1 本ずつ。正の数なら、実行する Spinel の Thread の数の上限）
      @concurrent = 0
      cv = toml.get("spinbind", "concurrent")
      if cv == "true"
        @concurrent = CONCURRENT_DEFAULT
      elsif cv != "" && cv != "false"
        n = 0
        cv.each_char do |c|
          raise Error, "[spinbind] concurrent は true / false か、Thread の数の上限（2 以上の整数）で書いてください: #{cv}" unless c >= "0" && c <= "9"
          n = n * 10 + (c.ord - "0".ord)
        end
        raise Error, "[spinbind] concurrent の Thread の数の上限は 2 から 1024 までです: #{cv}" if n < 2 || n > 1024
        @concurrent = n
      end

      @lib_name = str_or(toml.get("spinbind", "lib"), @package)
      check_ident(@lib_name, "[spinbind] lib")

      @rust_crate = str_or(toml.get("spinbind.rust", "crate"), @package)
      check_ident(@rust_crate, "[spinbind.rust] crate")
      if @targets.include?("rust") && RUST_RESERVED.include?(@rust_crate)
        raise Error, "Rust のクレート名 `#{@rust_crate}` は組み込みクレートと衝突します。[spinbind.rust] crate で別の名前を指定してください"
      end

      @csharp_namespace = str_or(toml.get("spinbind.csharp", "namespace"), Names.pascal(@package))
      # 名前空間は C# のコードと csproj のファイル名（<namespace>.csproj）にそのまま入る
      @csharp_namespace.split(".", -1).each { |seg| check_ident(seg, "[spinbind.csharp] namespace の `#{@csharp_namespace}` の") }

      # Swift のモジュール名（C のヘッダを読み込むモジュールは C<module>）。パッケージとディレクトリの名前にも使う
      @swift_module = str_or(toml.get("spinbind.swift", "module"), Names.pascal(@package))
      check_ident(@swift_module, "[spinbind.swift] module")

      # Ruby: 公開するモジュール・クラスを入れる名前空間のモジュール（HogeCore::Hoge.add）と、gem の名前（require する名前）
      @ruby_module = str_or(toml.get("spinbind.ruby", "module"), Names.pascal(@package))
      check_ident(@ruby_module, "[spinbind.ruby] module")
      unless @ruby_module[0] >= "A" && @ruby_module[0] <= "Z"
        raise Error, "[spinbind.ruby] module `#{@ruby_module}` は大文字で始めてください（Ruby の定数名）"
      end
      @ruby_gem = str_or(toml.get("spinbind.ruby", "gem"), @package)
      @ruby_gem.each_char do |c|
        unless (c >= "a" && c <= "z") || (c >= "0" && c <= "9") || c == "_" || c == "-"
          raise Error, "[spinbind.ruby] gem `#{@ruby_gem}` には小文字の英数字と _ と - だけが使えます"
        end
      end

      # Kotlin のパッケージ（既定はパッケージ名を小文字の英数字だけにしたもの: hoge_core -> hogecore）。
      # JNI のグルーの関数名（Java_<package>_SpbNative_...）とディレクトリにも入るので、小文字の英数字と _ だけにする
      @kotlin_package = str_or(toml.get("spinbind.kotlin", "package"), Names.pascal(@package).downcase)
      @kotlin_package.split(".", -1).each do |seg|
        ok = seg.length > 0 && !(seg[0] >= "0" && seg[0] <= "9") && !Generator::Kotlin::KEYWORDS.include?(seg)
        seg.each_char { |ch| ok = false unless (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") || ch == "_" }
        raise Error, "[spinbind.kotlin] package `#{@kotlin_package}` は、小文字の英数字と _ の名前を . でつないで書いてください（例: com.example.hogecore）" unless ok
      end
    end

    # 入口ファイルの絶対パス
    def entry_path
      File.expand_path(@entry, @root)
    end

    # 中間生成物を置くディレクトリ（spin の build/ 配下なので spin clean で消える）
    def build_dir
      File.join(@root, "build", "spinbind")
    end

    private

    def str_or(v, default)
      v == "" ? default : v
    end

    def check_entry(e)
      dot = e.index(".")
      if dot.nil? || dot == 0 || dot == e.length - 1
        raise Error, "[spinbind] entries の `#{e}` は `Module.method` の形で書いてください"
      end
      if e.include?("::")
        raise Error, "[spinbind] entries の `#{e}`: ネストしたモジュールは spinel --ext-entry が未対応です。トップレベルのモジュールに置いてください"
      end
    end

    # 英数字と extra の文字だけでできているか
    def check_chars(s, what, extra)
      ok = s.length > 0
      s.each_char do |c|
        ok = false unless (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9") || extra.include?(c)
      end
      raise Error, "#{what} `#{s}` には英数字と次の記号だけが使えます: #{extra}" unless ok
    end

    def check_ident(name, what)
      ok = name.length > 0 && !(name[0] >= "0" && name[0] <= "9")
      name.each_char do |c|
        ok = false unless (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9") || c == "_"
      end
      raise Error, "#{what} `#{name}` には英数字と _ だけが使えます" unless ok
    end
  end
end
