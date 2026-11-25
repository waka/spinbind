# Android native build rules: cross-built on Linux or macOS with the Android NDK's clang.
#
# - Targets android-arm64 (arm64-v8a, devices) and android-x64 (x86_64, emulator)
# - Shared libraries only, since apps load the .so with System.loadLibrary
# - NDK location comes from ANDROID_NDK_HOME or ANDROID_NDK_ROOT (GitHub's ubuntu runners set ANDROID_NDK_HOME)
# - The Spinel runtime is cross-built from source with the NDK and cached (CrossRuntime)
# - Minimum API level is API_LEVEL (Android 14): the runtime uses bionic functions added late
#   (backtrace in 33, statx in 30, __freadahead in 34)
module Spinbind
  module Platform
    class Android
      API_LEVEL = "34"
      RUNTIMES = ["libspinel_rt_pic.a", "libspinel_rt_mt_pic.a"]
      # Part of libc on bionic; no separate libraries exist
      DROP_LIBS = ["-lpthread", "-lrt"]

      def initialize(tc, scratch, arch)
        @scratch = scratch
        @rid = "android-" + arch
        @label = arch == "arm64" ? "Android (arm64-v8a)" : "Android (x86_64)"
        triple = arch == "arm64" ? "aarch64-linux-android" : "x86_64-linux-android"
        @cc = Util.shq(File.join(Android.toolchain_bin(scratch), triple + API_LEVEL + "-clang"))
        # The trailing c1 versions the build recipe; bump it when the flags change
        cr = CrossRuntime.new(tc, scratch, "android", @label, @rid + "-" + API_LEVEL + "-c1")
        @spinel_dir = cr.build(@cc, {}, RUNTIMES, "")
      end

      # The NDK toolchain bin directory; raises if the NDK is missing
      def self.toolchain_bin(scratch)
        ndk = ENV["ANDROID_NDK_HOME"].to_s
        ndk = ENV["ANDROID_NDK_ROOT"].to_s if ndk == ""
        if ndk == ""
          raise Error, "building for Android needs the Android NDK (set ANDROID_NDK_HOME or ANDROID_NDK_ROOT to the NDK directory)"
        end
        # The macOS NDK ships universal binaries under darwin-x86_64, even for Apple Silicon
        host = Util.host_os(scratch) == "macos" ? "darwin-x86_64" : "linux-x86_64"
        bin = File.join(ndk, "toolchains", "llvm", "prebuilt", host, "bin")
        unless File.exist?(File.join(bin, "aarch64-linux-android" + API_LEVEL + "-clang"))
          raise Error, "Android NDK clang for API #{API_LEVEL} not found (#{bin}); use NDK r26 or later"
        end
        bin
      end

      # Output directory name (same spelling as a .NET RID)
      def rid
        @rid
      end

      def scratch
        @scratch
      end

      def cc
        @cc
      end

      # Hide non-exported symbols as on Linux; headers come from the cached runtime's lib/.
      # Drop -ftls-model=initial-exec (same reason as Linux: System.loadLibrary uses dlopen).
      # -w silences clang's many warnings on the runtime headers, which spinbind cannot fix
      def compile_flags(info)
        lib = File.join(@spinel_dir, "lib")
        cflags = info.cflags.reject { |f| f.start_with?("-ftls-model=") }
        ["-O2", "-fPIC", "-fvisibility=hidden", "-w"] + Util.shq_all(cflags + info.defines) +
          ["-I" + Util.shq(lib), "-I" + Util.shq(File.join(lib, "regexp"))]
      end

      def runtime_inputs(info)
        unless info.links.empty?
          err = Native.carried_c_error(info.links, @rid)
          raise err unless err.nil?
          raise Error, "the Android build does not support the C code of Spinel's bundled packages (#{info.links.map { |l| File.basename(l) }.join(", ")}) yet" \
                       " (remove android from [spinbind] platforms to build for the other platforms)"
        end
        name = info.defines.include?("-DSP_THREADS") ? "libspinel_rt_mt_pic.a" : "libspinel_rt_pic.a"
        [File.join(@spinel_dir, "lib", name)]
      end

      # Exports, undefined-symbol checks and dlclose handling match Linux.
      # Set 16 KB pages explicitly (required by Google Play; only the default from NDK r28) so older NDKs match
      def link(lib, objs, info, exports, out_dir, scratch)
        shared = File.join(out_dir, "lib" + lib + ".so")
        nodelete = info.defines.include?("-DSP_THREADS") ? " -Wl,-z,nodelete" : ""
        vs = File.join(scratch, "exports.map")
        File.write(vs, "{\n  global:\n" + exports.map { |e| "    #{e};\n" }.join + "  local: *;\n};\n")
        libs = info.libs.reject { |l| DROP_LIBS.include?(l) }
        cmd = @cc + " -shared -o " + Util.shq(shared) + " " + objs.map { |o| Util.shq(o) }.join(" ") + " " +
              Util.shq_all(libs).join(" ") + " -Wl,--version-script=" + Util.shq(vs) + " -Wl,--exclude-libs,ALL -Wl,-z,defs" +
              " -Wl,-z,max-page-size=16384" + nodelete
        raise Error, "failed to link the shared library for #{@label}" unless Util.run(cmd, true)
        [shared]
      end
    end
  end
end
