# iOS native build rules: cross-built on macOS with Xcode's clang.
#
# - Targets ios-arm64 (devices) and iossimulator-arm64 (Apple Silicon); the x86_64 simulator is not supported
# - Static libraries only (app-bundled dylibs would need a .framework), merged with the runtime into one
#   relocatable object with non-exported symbols made local, as on macOS
# - The Spinel runtime is cross-built from source with the iOS SDK and cached (CrossRuntime)
# - Minimum iOS version is MIN_VERSION (matches platforms in the generated Package.swift)
module Spinbind
  module Platform
    class Ios
      MIN_VERSION = "13.0"
      RUNTIMES = ["libspinel_rt_pic.a", "libspinel_rt_mt_pic.a"]

      def initialize(tc, scratch, simulator)
        @scratch = scratch
        sdk = simulator ? "iphonesimulator" : "iphoneos"
        @rid = simulator ? "iossimulator-arm64" : "ios-arm64"
        @label = simulator ? "iOS Simulator" : "iOS"
        if Util.capture("xcrun --sdk " + sdk + " --show-sdk-path", scratch).to_s == ""
          raise Error, "building for #{@label} needs Xcode with the #{sdk} SDK (xcrun --sdk #{sdk} --show-sdk-path failed)"
        end
        @cc = "xcrun --sdk " + sdk + " clang -target arm64-apple-ios" + MIN_VERSION + (simulator ? "-simulator" : "")
        # Build the runtime with -fno-common too (see macos.rb; e.g. sp_sig_async_ok in sp_cold.c).
        # The trailing c3 versions the build recipe; c2 shipped a netinet/tcp_fsm.h stand-in, obsolete since Spinel #12427
        key = @rid + "-" + MIN_VERSION
        cr = CrossRuntime.new(tc, scratch, "ios", @label, key + "-c3")
        @spinel_dir = cr.build(@cc + " -fno-common", {}, RUNTIMES, key + "-c2")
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

      # Hide non-exported symbols as on macOS; headers come from the cached runtime's lib/.
      # -w silences clang's many warnings on the runtime headers, which spinbind cannot fix
      def compile_flags(info)
        lib = File.join(@spinel_dir, "lib")
        cflags = info.cflags.reject { |f| f.start_with?("-ftls-model=") }
        ["-O2", "-fPIC", "-fvisibility=hidden", "-fno-common", "-w"] + Util.shq_all(cflags + info.defines) +
          ["-I" + Util.shq(lib), "-I" + Util.shq(File.join(lib, "regexp"))]
      end

      def runtime_inputs(info)
        unless info.links.empty?
          err = Native.carried_c_error(info.links, @rid)
          raise err unless err.nil?
          raise Error, "the iOS build does not support the C code of Spinel's bundled packages (#{info.links.map { |l| File.basename(l) }.join(", ")}) yet" \
                       " (remove ios from [spinbind] platforms to build for the other platforms)"
        end
        name = info.defines.include?("-DSP_THREADS") ? "libspinel_rt_mt_pic.a" : "libspinel_rt_pic.a"
        [File.join(@spinel_dir, "lib", name)]
      end

      def link(lib, objs, info, exports, out_dir, scratch)
        static = Apple.static_lib(@cc, lib, objs, Apple.exports_file(exports, scratch), out_dir, scratch, @label)
        Native.write_libs(out_dir, lib, info)
        [static]
      end
    end
  end
end
