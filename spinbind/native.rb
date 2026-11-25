# Builds the native libraries.
#
# Compile flags come from the build info printed by `spinel --print-build -c` (cflag / include /
# define / link / runtime / lib); Platform::* fills in per-platform differences (PIC runtime,
# Windows runtime and flags).
module Spinbind
  class BuildInfo
    attr_reader :cflags, :includes, :defines, :links, :runtime, :libs

    def self.parse(text)
      b = BuildInfo.new
      text.split("\n").each do |line|
        sp = line.index(" ")
        next if sp.nil?
        b.add(line[0, sp], line[sp + 1, line.length - sp - 1].strip)
      end
      b
    end

    def initialize
      @cflags = []
      @includes = []
      @defines = []
      @links = []
      @runtime = ""
      @libs = []
    end

    def add(kind, val)
      case kind
      when "cflag" then @cflags.push(val)
      when "include" then @includes.push(val)
      when "define" then @defines.push(val)
      when "link" then @links.push(val)
      when "runtime" then @runtime = val
      when "lib" then @libs.push(val)
      end
    end
  end

  module Native
    PLATFORMS = ["linux", "windows", "macos", "ios", "android"]
    # Host OSes that can build each platform. windows: cross-built on Linux with mingw-w64; macos: macOS only;
    # ios: cross-built on macOS with Xcode's clang; android: cross-built on Linux or macOS with the NDK's clang.
    BUILD_HOSTS = { "linux" => ["linux"], "windows" => ["linux"], "macos" => ["macos"], "ios" => ["macos"], "android" => ["linux", "macos"] }

    # Symbols exported from the static library. The Kotlin JNI glue (Java_*) is only used from the
    # shared library the JVM loads, so it stays local here; static libraries export only spb_<lib>_*.
    def self.static_exports(exports)
      exports.reject { |e| e.start_with?("Java_") }
    end

    # Writes <lib>.libs: extra system libraries static linkers must add, one flag per line.
    def self.write_libs(out_dir, lib, info)
      File.write(File.join(out_dir, lib + ".libs"), info.libs.join("\n") + "\n")
    end

    # Non-PIC archive / object path -> PIC variant (foo.a -> foo_pic.a).
    def self.pic_path(path)
      dot = path.rindex(".")
      return path + "_pic" if dot.nil?
      path[0, dot] + "_pic" + path[dot, path.length - dot]
    end

    # Cache where spin puts compiled package C (same rule as spin).
    def self.spin_native_cache
      d = ENV["SPIN_NATIVE_CACHE"].to_s
      return File.expand_path(d) if d != ""
      base = ENV["XDG_CACHE_HOME"].to_s
      base = File.join(ENV["HOME"].to_s, ".cache") if base == ""
      File.join(base, "spin", "native")
    end

    # Readable name for an object built from C bundled in a spin package (inside spin's cache),
    # used in the error message. nil for objects outside the cache.
    def self.carried_c_name(obj)
      cache = spin_native_cache + "/"
      return nil unless obj.start_with?(cache)
      rest = obj[cache.length, obj.length - cache.length]
      slash = rest.index("/")
      return nil if slash.nil?
      # Directory name is <package>-<version>-<compiler>; drop the compiler part.
      dir = rest[0, slash]
      dash = dir.rindex("-")
      pkg = dash.nil? ? dir : dir[0, dash]
      rel = rest[slash + 1, rest.length - slash - 1]
      rel = rel[0, rel.length - 2] + ".c" if rel.end_with?(".o")
      rel + " in " + pkg
    end

    # Error explaining that bundled package C can't be linked, naming the package and the workaround.
    def self.carried_c_error(objs, rid)
      names = objs.map { |o| carried_c_name(o) }.compact.uniq
      return nil if names.empty?
      Error.new("C bundled with spin packages (#{names.join(", ")}) cannot be used with spinbind (#{rid})\n" \
                "  spin compiles a package's C only for executables, so there is no position-independent code (-fPIC)\n" \
                "  for a shared library and no object for Windows. Stop using that package (switch to one that bundles\n" \
                "  no C), or use that C library directly from the host (Rust / C#)")
    end

    # Platform rules to build for a platform name (ios and android yield two: device and simulator/emulator).
    # scratch is the parent of the per-platform work directories.
    def self.platforms(name, tc, scratch)
      return [Platform::Linux.new(sub(scratch, name))] if name == "linux"
      return [Platform::Windows.new(tc, sub(scratch, name))] if name == "windows"
      return [Platform::Macos.new(tc, sub(scratch, name))] if name == "macos"
      return [Platform::Ios.new(tc, sub(scratch, "ios"), false), Platform::Ios.new(tc, sub(scratch, "iossimulator"), true)] if name == "ios"
      return [Platform::Android.new(tc, sub(scratch, "android-arm64"), "arm64"), Platform::Android.new(tc, sub(scratch, "android-x64"), "x64")] if name == "android"
      raise Error, "unknown value in [spinbind] platforms: #{name} (#{PLATFORMS.join(" / ")})"
    end

    def self.sub(parent, name)
      d = File.join(parent, name)
      Util.mkdir_p(d)
      d
    end

    # Writes the public header and builds each platform's library; returns the output paths.
    def self.build(config, tc, model, info, core_c)
      # For threaded cores (-DSP_THREADS) the shim switches to a dispatch thread via the preprocessor.
      # Each platform's runtime_inputs picks the mt runtime.
      lib = config.lib_name
      native_dir = File.join(config.out_dir, "native")
      Util.mkdir_p(native_dir)
      header = File.join(native_dir, lib + ".h")
      File.write(header, Generator::Shim.header(lib, model))
      shim_c = File.join(config.build_dir, lib + "_shim.c")
      File.write(shim_c, Generator::Shim.source(lib, model, File.basename(core_c, ".c") + ".h", config.concurrent))
      exports = model.entries.map { |e| Names.shim_func(lib, e) } +
                ["spb_#{lib}_free", "spb_#{lib}_alloc", "spb_#{lib}_error_free", "spb_#{lib}_retain", "spb_#{lib}_release"]
      exports += ["spb_#{lib}_class_of", "spb_#{lib}_is_a"] unless model.classes.empty?

      # Kotlin JNI glue, linked into the Linux, macOS and Android libraries.
      jni_c = ""
      if config.targets.include?("kotlin")
        jni_c = File.join(config.build_dir, lib + "_jni.c")
        File.write(jni_c, Generator::Kotlin.jni_source(config, model))
      end

      outs = [header]
      # Skip platforms this host can't build, with a warning, so one spin.toml works on both Linux and macOS.
      host = Util.host_os(config.build_dir)
      buildable = config.platforms.select { |p| BUILD_HOSTS[p].include?(host) }
      (config.platforms - buildable).each do |p|
        $stderr.puts "spinbind: warning: skipping the native library for #{p}, which cannot be built on this host (#{host})"
      end
      raise Error, "[spinbind] platforms has nothing buildable on this host (#{host}) (#{config.platforms.join(" / ")})" if buildable.empty?
      pfs = []
      buildable.each do |name|
        platforms(name, tc, config.build_dir).each { |pf| pfs.push(pf) }
      end
      pfs.each do |pf|
        scratch = pf.scratch
        out_dir = File.join(native_dir, pf.rid)
        Util.mkdir_p(out_dir)
        flags = pf.compile_flags(info) + ["-I" + Util.shq(config.build_dir), "-I" + Util.shq(native_dir)]
        objs = []
        srcs = [core_c, shim_c]
        pf_exports = exports
        if jni_c != "" && Generator::Kotlin.jni_platform?(pf.rid)
          srcs = srcs + [jni_c]
          pf_exports = exports + Generator::Kotlin.jni_exports(config, model)
        end
        srcs.each do |src|
          obj = File.join(scratch, File.basename(src, ".c") + ".o")
          # Like make's CC, the compiler is a command that may include args (e.g. ccache cc).
          f = flags
          f = flags + Generator::Kotlin.jni_cflags(pf.rid, scratch) if src == jni_c
          cmd = pf.cc + " -c " + f.join(" ") + " " + Util.shq(src) + " -o " + Util.shq(obj)
          raise Error, "compiling #{File.basename(src)} for #{pf.rid} failed" unless Util.run(cmd, true)
          objs.push(obj)
        end
        outs.concat(pf.link(lib, objs + pf.runtime_inputs(info), info, pf_exports, out_dir, scratch))
      end
      outs
    end
  end
end
