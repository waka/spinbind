# CLI entry point, called as Spinbind.run(ARGV) from the core's bin/spinbind.rb.
module Spinbind
  USAGE = <<TXT
usage: spin run spinbind [-- OPTIONS]

  Builds the native library and the Rust / C# / Swift / Ruby / Kotlin bindings as configured in [spinbind] of spin.toml.

options:
  --dump-ir   print the analysis result (IR)
  --no-build  analyze only (build neither the native library nor the bindings)
  -h, --help  show this help

environment:
  SPINEL_PATH                spinel executable (or its directory); searched in PATH if unset
  SPINEL_HDR_DIR             lib directory of the Spinel runtime; found relative to spinel if unset
  CC                         C compiler for Linux (default: cc)
  SPINBIND_MINGW_CC          C compiler for Windows (default: x86_64-w64-mingw32-gcc-posix)
  SPINEL_WINDOWS_RUNTIME_DIR Spinel cross-built for Windows (built and cached automatically if unset)
  XDG_CACHE_HOME             cache location (default: ~/.cache; holds the Windows, macOS and iOS runtimes)
  SPINBIND_VERBOSE           print the commands being run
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
        raise Error, "unknown option: #{a}"
      end
    end
    root = Util.find_root(Dir.pwd)
    raise Error, "spin.toml not found (run this in the core directory)" if root == ""
    config = Config.load(root)
    tc = Toolchain.detect
    stale = tc.stale_parts
    unless stale.empty?
      # A mismatch with the header makes the generated C fail with obscure errors (undefined identifiers etc.).
      $stderr.puts "spinbind: warning: Spinel's #{stale.map { |p| File.basename(p) }.join(" / ")} is older than the runtime header (#{File.join(tc.runtime_dir, "spinel_rt.h")})" \
                   " (after updating Spinel, run `make && make runtime-pic` in the Spinel source)"
    end
    an = analyze(config, tc)
    model = an.model
    puts model.dump if dump
    puts "spinbind: analyzed #{model.entries.length} methods (#{config.package})"
    NameCheck.check(config, model)
    return unless build
    outs = Native.build(config, tc, model, an.info, an.core_c)
    outs.each { |o| puts "spinbind: #{o}" }
    puts "spinbind: " + Generator::Rust.generate(config, model) if config.targets.include?("rust")
    puts "spinbind: " + Generator::Swift.generate(config, model, an.info) if config.targets.include?("swift")
    puts "spinbind: " + Generator::Ruby.generate(config, model) if config.targets.include?("ruby")
    puts "spinbind: " + Generator::Kotlin.generate(config, model) if config.targets.include?("kotlin")
    if config.targets.include?("csharp")
      # If a namespace segment equals a module name, `Hoge.Add` resolves to the namespace on the consumer side.
      segs = config.csharp_namespace.split(".")
      model.entries.map { |e| e.mod }.uniq.each do |m|
        if segs.include?(m)
          $stderr.puts "spinbind: warning: the C# namespace #{config.csharp_namespace} contains the module name #{m}, so #{m}.Xxx resolves to the namespace on the consumer side (consider changing [spinbind.csharp] namespace)"
        end
      end
      puts "spinbind: " + Generator::Csharp.generate(config, model)
    end
  rescue Error => e
    $stderr.puts "spinbind: " + e.message
    exit 1
  end

  # Analysis result: IR, build info, and path of the library C emitted by spinel.
  class Analysis
    attr_reader :model, :info, :core_c

    def initialize(model, info, core_c)
      @model = model
      @info = info
      @core_c = core_c
    end
  end

  # Runs spinel to emit the library C and contract header, then builds the IR.
  def self.analyze(config, tc)
    entry = config.entry_path
    raise Error, "entry file #{entry} not found (set it with [spinbind] entry)" unless File.exist?(entry)
    dir = config.build_dir
    Util.mkdir_p(dir)
    init_func = "spb_init_" + config.lib_name
    c_out = File.join(dir, config.lib_name + "_core.c")
    h_out = File.join(dir, config.lib_name + "_core.h")
    File.delete(h_out) if File.exist?(h_out)
    flags = tc.spin_flags(config.root, dir)
    entries = config.entries.dup
    fns = []
    parents = {}
    # When exporting classes or block-taking functions, a generated facade becomes the spinel entry.
    # Block-taking module functions are exported via their facade wrappers, not the originals.
    res = Facade.generate(config, tc, flags, dir)
    unless res[0].nil?
      entry = res[0]
      fns = res[1]
      parents = res[2]
      entries = entries.reject { |x| res[3].include?(x) }
      fns.each { |f| entries.push(f.entry) }
      # SpinbindSlot.take_* fetch objects passed to blocks; called by the shim from C, not exposed to hosts.
      res[4].each { |t| entries.push(t) }
    end
    # --print-build also prints build info to stdout alongside the C and contract header.
    info_out = File.join(dir, "build_info.txt")
    cmd = Util.shq(tc.spinel) + " " + flags + " " + Util.shq(entry) +
          " -c --print-build --no-line-map --force" +
          " --ext-init " + init_func +
          " --ext-entry " + Util.shq(entries.join(",")) +
          " -o " + Util.shq(c_out)
    raise Error, "spinel compilation failed" unless Util.run_filtered(cmd + " > " + Util.shq(info_out), dir)
    info = BuildInfo.parse(File.read(info_out))
    raise Error, "contract header #{h_out} was not generated" unless File.exist?(h_out)
    funcs = Contract.parse(File.read(h_out))

    # Run --emit-types on the same input for definition locations and inferred signatures.
    # It is a separate run because combining it with -S emits no contract header.
    j_out = File.join(dir, config.lib_name + "_types.json")
    File.delete(j_out) if File.exist?(j_out)
    tcmd = Util.shq(tc.spinel) + " " + flags + " " + Util.shq(entry) +
           " --emit-types --ext-init " + init_func +
           " --ext-entry " + Util.shq(entries.join(",")) +
           " -o " + Util.shq(j_out)
    # Warnings were already shown by the C run, so discard stderr here.
    raise Error, "spinel --emit-types failed" unless Util.run(tcmd + " 2> /dev/null", true)
    defs = EmitTypes.collect(File.read(j_out), entries, config.root)
    model = Types.build(config, funcs, defs, init_func, entries, fns)
    model.parents = parents
    Analysis.new(model, info, c_out)
  end
end
