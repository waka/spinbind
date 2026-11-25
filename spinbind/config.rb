# Reads the [spinbind] section of spin.toml, fills in defaults and validates it.
module Spinbind
  class Config
    TARGETS = ["rust", "csharp", "swift", "ruby", "kotlin"]
    # Generated when targets is omitted.
    DEFAULT_TARGETS = ["rust", "csharp"]
    # Names that clash with Rust's built-in crates.
    RUST_RESERVED = ["core", "std", "alloc", "proc_macro", "test"]
    KNOWN_KEYS = ["entry", "entries", "classes", "out", "targets", "lib", "platforms", "concurrent"]
    # Thread pool size limit for concurrent = true.
    CONCURRENT_DEFAULT = 64

    attr_reader :root, :package, :entry, :entries, :out_dir, :targets,
                :lib_name, :platforms, :rust_crate, :csharp_namespace, :classes, :swift_module,
                :version, :ruby_module, :ruby_gem, :concurrent, :kotlin_package

    def self.load(root)
      path = File.join(root, "spin.toml")
      raise Error, "#{path} not found" unless File.exist?(path)
      Config.new(root, Toml.parse(File.read(path)))
    end

    def initialize(root, toml)
      @root = root
      @package = toml.get("package", "name")
      raise Error, "spin.toml has no [package] name" if @package == ""
      # Validated because it is embedded in generated code (gemspec string literals, Rust docs, etc.).
      check_chars(@package, "[package] name", "_-")
      # Version of the generated gem; defaults to 0.0.0.
      @version = str_or(toml.get("package", "version"), "0.0.0")
      check_chars(@version, "[package] version", ".+-")
      unless toml.table?("spinbind")
        raise Error, "spin.toml has no [spinbind] section (add entries = [\"Mod.method\"])"
      end
      toml.keys("spinbind").each do |k|
        raise Error, "unknown key in [spinbind]: #{k}" unless KNOWN_KEYS.include?(k)
      end

      # Reject scalar/array mixups, which would otherwise silently fall back to empty or default values.
      ["entries", "classes", "targets", "platforms"].each do |k|
        raise Error, "[spinbind] #{k} must be an array (e.g. #{k} = [\"...\"])" if toml.scalar?("spinbind", k)
      end
      ["entry", "out", "lib"].each do |k|
        raise Error, "[spinbind] #{k} must be a string (e.g. #{k} = \"...\")" if toml.array?("spinbind", k)
      end

      @entry = str_or(toml.get("spinbind", "entry"), @package + ".rb")
      # Must be relative to spin.toml: the generated facade require_relative's it from build/spinbind/.
      raise Error, "[spinbind] entry must be a path relative to spin.toml: #{@entry}" if @entry.start_with?("/")
      @entries = toml.get_array("spinbind", "entries")
      @entries.each { |e| check_entry(e) }
      # Classes whose new and public instance methods are exported.
      @classes = toml.get_array("spinbind", "classes")
      @classes.each do |c|
        if c.include?("::") || !(c[0] >= "A" && c[0] <= "Z")
          raise Error, "[spinbind] classes: `#{c}` must be a top-level class name (nested classes are not supported)"
        end
        # Class names go verbatim into generated Ruby/C/Rust/C# identifiers and file names.
        check_ident(c, "[spinbind] classes")
      end
      if @entries.empty? && @classes.empty?
        raise Error, "[spinbind] entries and classes are both empty (e.g. entries = [\"Hoge.add\"], classes = [\"TodoList\"])"
      end

      @out_dir = File.expand_path(str_or(toml.get("spinbind", "out"), "bindings"), root)
      @targets = toml.has?("spinbind", "targets") ? toml.get_array("spinbind", "targets") : DEFAULT_TARGETS.dup
      @targets.each do |t|
        raise Error, "unknown value in [spinbind] targets: #{t} (#{TARGETS.join(" / ")})" unless TARGETS.include?(t)
      end

      # Platforms to build the native library for (default linux). windows is cross-built from Linux with mingw-w64;
      # macos builds on macOS; ios cross-builds device and simulator on macOS; android cross-builds device and emulator on Linux or macOS.
      @platforms = toml.has?("spinbind", "platforms") ? toml.get_array("spinbind", "platforms") : ["linux"]
      @platforms.each do |pf|
        raise Error, "unknown value in [spinbind] platforms: #{pf} (#{Native::PLATFORMS.join(" / ")})" unless Native::PLATFORMS.include?(pf)
      end

      # Run host calls concurrently: 0 serializes them; a positive number caps the Spinel threads.
      @concurrent = 0
      cv = toml.get("spinbind", "concurrent")
      if cv == "true"
        @concurrent = CONCURRENT_DEFAULT
      elsif cv != "" && cv != "false"
        n = 0
        cv.each_char do |c|
          raise Error, "[spinbind] concurrent must be true / false or a Thread count limit (an integer of 2 or more): #{cv}" unless c >= "0" && c <= "9"
          n = n * 10 + (c.ord - "0".ord)
        end
        raise Error, "[spinbind] concurrent Thread count limit must be between 2 and 1024: #{cv}" if n < 2 || n > 1024
        @concurrent = n
      end

      @lib_name = str_or(toml.get("spinbind", "lib"), @package)
      check_ident(@lib_name, "[spinbind] lib")

      @rust_crate = str_or(toml.get("spinbind.rust", "crate"), @package)
      check_ident(@rust_crate, "[spinbind.rust] crate")
      if @targets.include?("rust") && RUST_RESERVED.include?(@rust_crate)
        raise Error, "Rust crate name `#{@rust_crate}` collides with a built-in crate (set another name with [spinbind.rust] crate)"
      end

      @csharp_namespace = str_or(toml.get("spinbind.csharp", "namespace"), Names.pascal(@package))
      # The namespace goes verbatim into C# code and the csproj file name (<namespace>.csproj).
      @csharp_namespace.split(".", -1).each { |seg| check_ident(seg, "[spinbind.csharp] namespace `#{@csharp_namespace}`: segment") }

      # Swift module name (the C header module is C<module>); also used for the package and directory names.
      @swift_module = str_or(toml.get("spinbind.swift", "module"), Names.pascal(@package))
      check_ident(@swift_module, "[spinbind.swift] module")

      # Ruby: namespace module for exported modules/classes (HogeCore::Hoge.add) and the gem (require) name.
      @ruby_module = str_or(toml.get("spinbind.ruby", "module"), Names.pascal(@package))
      check_ident(@ruby_module, "[spinbind.ruby] module")
      unless @ruby_module[0] >= "A" && @ruby_module[0] <= "Z"
        raise Error, "[spinbind.ruby] module `#{@ruby_module}` must start with an uppercase letter (it is a Ruby constant name)"
      end
      @ruby_gem = str_or(toml.get("spinbind.ruby", "gem"), @package)
      @ruby_gem.each_char do |c|
        unless (c >= "a" && c <= "z") || (c >= "0" && c <= "9") || c == "_" || c == "-"
          raise Error, "[spinbind.ruby] gem `#{@ruby_gem}` may contain only lowercase alphanumerics, _ and -"
        end
      end

      # Kotlin package (default: package name reduced to lowercase alphanumerics, hoge_core -> hogecore).
      # Restricted to lowercase alphanumerics and _ since it appears in JNI glue names (Java_<package>_SpbNative_...) and directories.
      @kotlin_package = str_or(toml.get("spinbind.kotlin", "package"), Names.pascal(@package).downcase)
      @kotlin_package.split(".", -1).each do |seg|
        ok = seg.length > 0 && !(seg[0] >= "0" && seg[0] <= "9") && !Generator::Kotlin::KEYWORDS.include?(seg)
        seg.each_char { |ch| ok = false unless (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") || ch == "_" }
        raise Error, "[spinbind.kotlin] package `#{@kotlin_package}` must be names of lowercase alphanumerics and _ joined by . (e.g. com.example.hogecore)" unless ok
      end
    end

    # Absolute path of the entry file.
    def entry_path
      File.expand_path(@entry, @root)
    end

    # Intermediate output dir; under spin's build/, so spin clean removes it.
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
        raise Error, "[spinbind] entries: `#{e}` must be in the form `Module.method`"
      end
      if e.include?("::")
        raise Error, "[spinbind] entries: `#{e}`: spinel --ext-entry does not support nested modules (put it in a top-level module)"
      end
    end

    # Only alphanumerics and the characters in extra.
    def check_chars(s, what, extra)
      ok = s.length > 0
      s.each_char do |c|
        ok = false unless (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9") || extra.include?(c)
      end
      raise Error, "#{what} `#{s}` may contain only alphanumerics and these characters: #{extra}" unless ok
    end

    def check_ident(name, what)
      ok = name.length > 0 && !(name[0] >= "0" && name[0] <= "9")
      name.each_char do |c|
        ok = false unless (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9") || c == "_"
      end
      raise Error, "#{what} `#{name}` may contain only alphanumerics and _" unless ok
    end
  end
end
