# コマンドライン入口。コア側の bin/spinbind.rb から Spinbind.run(ARGV) で呼ばれる。
module Spinbind
  USAGE = <<TXT
usage: spin run spinbind [-- OPTIONS]

  spin.toml の [spinbind] に従って、ネイティブライブラリと Rust / C# / Swift / Ruby のバインディングを生成する。

options:
  --dump-ir   解析結果（IR）を表示する
  --no-build  解析だけ行う（ネイティブライブラリもバインディングも生成しない）
  -h, --help  このヘルプを表示する

environment:
  SPINEL_PATH                spinel の実行ファイル（またはそのディレクトリ）。無ければ PATH から探す
  SPINEL_HDR_DIR             Spinel ランタイムの lib ディレクトリ。無ければ spinel の位置から探す
  CC                         Linux 向けの C コンパイラ（既定: cc）
  SPINBIND_MINGW_CC          Windows 向けの C コンパイラ（既定: x86_64-w64-mingw32-gcc-posix）
  SPINEL_WINDOWS_RUNTIME_DIR Windows 用にクロスビルドした Spinel（無ければ自動でビルドしてキャッシュする）
  XDG_CACHE_HOME             キャッシュの場所（既定: ~/.cache。Windows 用・macOS 用・iOS 用ランタイムを置く）
  SPINBIND_VERBOSE           実行するコマンドを表示する
TXT

  def self.run(argv)
    dump = false
    build = true
    argv.each do |a|
      if a == "-h" || a == "--help"
        puts USAGE
        return
      elsif a == "--dump-ir"
        dump = true
      elsif a == "--no-build"
        build = false
      else
        raise Error, "未知のオプションです: #{a}"
      end
    end
    root = Util.find_root(Dir.pwd)
    raise Error, "spin.toml が見つかりません（コアのディレクトリで実行してください）" if root == ""
    config = Config.load(root)
    tc = Toolchain.detect
    stale = tc.stale_parts
    unless stale.empty?
      # ヘッダと食い違うと、生成 C のコンパイルが分かりにくいエラー（未定義の識別子など）で失敗する
      $stderr.puts "spinbind: 警告: Spinel の #{stale.map { |p| File.basename(p) }.join(" / ")} がランタイムのヘッダ（#{File.join(tc.runtime_dir, "spinel_rt.h")}）より古いです。" \
                   "Spinel を更新した後なら、Spinel のソースで `make && make runtime-pic` を実行してください"
    end
    an = analyze(config, tc)
    model = an.model
    puts model.dump if dump
    puts "spinbind: #{model.entries.length} 個のメソッドを解析しました（#{config.package}）"
    NameCheck.check(config, model)
    Generator::Kotlin.check(model) if config.targets.include?("kotlin")
    return unless build
    outs = Native.build(config, tc, model, an.info, an.core_c)
    outs.each { |o| puts "spinbind: #{o}" }
    puts "spinbind: " + Generator::Rust.generate(config, model) if config.targets.include?("rust")
    puts "spinbind: " + Generator::Swift.generate(config, model, an.info) if config.targets.include?("swift")
    puts "spinbind: " + Generator::Ruby.generate(config, model) if config.targets.include?("ruby")
    puts "spinbind: " + Generator::Kotlin.generate(config, model) if config.targets.include?("kotlin")
    if config.targets.include?("csharp")
      # 名前空間の一部がモジュール名と同じだと、利用側で `Hoge.Add` が名前空間として解決されてしまう
      segs = config.csharp_namespace.split(".")
      model.entries.map { |e| e.mod }.uniq.each do |m|
        if segs.include?(m)
          $stderr.puts "spinbind: 警告: C# の名前空間 #{config.csharp_namespace} にモジュール名 #{m} が含まれています。利用側で #{m}.Xxx が名前空間として解釈されるので、[spinbind.csharp] namespace の変更をおすすめします"
        end
      end
      puts "spinbind: " + Generator::Csharp.generate(config, model)
    end
  rescue Error => e
    $stderr.puts "spinbind: " + e.message
    exit 1
  end

  # 解析結果: IR、ビルド材料、spinel が出力したライブラリ用 C のパス
  class Analysis
    attr_reader :model, :info, :core_c

    def initialize(model, info, core_c)
      @model = model
      @info = info
      @core_c = core_c
    end
  end

  # spinel でライブラリ用の C と契約ヘッダを出力し、IR を作る
  def self.analyze(config, tc)
    entry = config.entry_path
    raise Error, "入口ファイル #{entry} がありません（[spinbind] entry で指定できます）" unless File.exist?(entry)
    dir = config.build_dir
    Util.mkdir_p(dir)
    init_func = "spb_init_" + config.lib_name
    c_out = File.join(dir, config.lib_name + "_core.c")
    h_out = File.join(dir, config.lib_name + "_core.h")
    File.delete(h_out) if File.exist?(h_out)
    # spin flags の出力は spin が組み立てた絶対パスなので、そのままコマンドラインに足す
    flags = tc.spin_flags(config.root, dir)
    # クラスを公開する場合は、ファサードを生成してそれを spinel の入口にする
    entries = config.entries.dup
    fns = []
    parents = {}
    # クラスやブロックを取る関数を公開する場合は、ファサードを生成してそれを spinel の入口にする。
    # ブロックを取るモジュール関数は、元の関数ではなくファサードの関数を公開する
    res = Facade.generate(config, tc, flags, dir)
    unless res[0].nil?
      entry = res[0]
      fns = res[1]
      parents = res[2]
      entries = entries.reject { |x| res[3].include?(x) }
      fns.each { |f| entries.push(f.entry) }
      # ブロックに渡されたオブジェクトを取り出す SpinbindSlot.take_*（shim が C から呼ぶ。ホストには公開しない）
      res[4].each { |t| entries.push(t) }
    end
    # --print-build を付けると、C と契約ヘッダの出力に加えてビルド材料が標準出力に出る
    info_out = File.join(dir, "build_info.txt")
    cmd = Util.shq(tc.spinel) + " " + flags + " " + Util.shq(entry) +
          " -c --print-build --no-line-map --force" +
          " --ext-init " + init_func +
          " --ext-entry " + Util.shq(entries.join(",")) +
          " -o " + Util.shq(c_out)
    raise Error, "spinel でのコンパイルに失敗しました" unless Util.run_filtered(cmd + " > " + Util.shq(info_out), dir)
    info = BuildInfo.parse(File.read(info_out))
    raise Error, "契約ヘッダ #{h_out} が出力されませんでした" unless File.exist?(h_out)
    funcs = Contract.parse(File.read(h_out))

    # 同じ入力で --emit-types を実行し、メソッドの定義場所と推論されたシグネチャを得る
    # （-S と組み合わせても契約ヘッダは出ないので、C の出力とは別に実行する）
    j_out = File.join(dir, config.lib_name + "_types.json")
    File.delete(j_out) if File.exist?(j_out)
    tcmd = Util.shq(tc.spinel) + " " + flags + " " + Util.shq(entry) +
           " --emit-types --ext-init " + init_func +
           " --ext-entry " + Util.shq(entries.join(",")) +
           " -o " + Util.shq(j_out)
    # C の出力で警告は表示済みなので、ここでは標準エラーごと捨てる
    raise Error, "spinel --emit-types に失敗しました" unless Util.run(tcmd + " 2> /dev/null", true)
    defs = EmitTypes.collect(File.read(j_out), entries, config.root)
    model = Types.build(config, funcs, defs, init_func, entries, fns)
    model.parents = parents
    Analysis.new(model, info, c_out)
  end
end
