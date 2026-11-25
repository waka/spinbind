# macOS native build rules (built on macOS only; no cross-build from Linux).
#
# - The dylib's install_name is @rpath/lib<lib>.dylib so consumers (C# output dirs, app bundles) choose its location
# - Export control and static libraries are shared with iOS (platform/apple.rb)
# - Generated C, shim and runtime are all compiled with -fno-common. Apple clang makes tentative definitions
#   (uninitialized globals such as _sp_proc_blk from spinel_rt.h or the runtime's _sp_class_name_fn) common
#   symbols, which ld -r's -exported_symbols_list cannot hide (and ld-prime has no ld -r -d). Left global,
#   two statically linked Spinel libraries would silently share them. A runtime from make runtime-pic lacks
#   -fno-common, so it is rebuilt from Spinel's source and cached (CrossRuntime, as for Windows and iOS)
module Spinbind
  module Platform
    class Macos
      RUNTIMES = ["libspinel_rt_pic.a", "libspinel_rt_mt_pic.a"]

      def initialize(tc, scratch)
        @tc = tc
        @scratch = scratch
        @rid = "osx-" + Util.arch(scratch)
        @spinel_dir = ""
      end

      def scratch
        @scratch
      end

      # Output directory name (same spelling as a .NET RID)
      def rid
        @rid
      end

      def cc
        ENV["CC"].to_s == "" ? "cc" : ENV["CC"].to_s
      end

      # Drop -ftls-model=initial-exec as on Linux (unusable in dlopen'd libraries); -fno-common: see the file header
      def compile_flags(info)
        cflags = info.cflags.reject { |f| f.start_with?("-ftls-model=") }
        ["-O2", "-fPIC", "-fvisibility=hidden", "-fno-common"] + Util.shq_all(cflags + info.defines) +
          info.includes.map { |i| "-I" + Util.shq(i) }
      end

      # The -fno-common PIC runtime plus the bundled packages' _pic.o from make runtime-pic. Those are not
      # rebuilt, so tentative definitions in package C stay exported
      def runtime_inputs(info)
        raise Error, "spinel build info has no runtime" if info.runtime == ""
        name = info.defines.include?("-DSP_THREADS") ? "libspinel_rt_mt_pic.a" : "libspinel_rt_pic.a"
        runtime = File.join(runtime_dir, "lib", name)
        err = Native.carried_c_error(info.links, @rid)
        raise err unless err.nil?
        links = info.links.map do |l|
          pl = Native.pic_path(l)
          unless File.exist?(pl)
            raise Error, "position-independent #{pl} of #{l} not found (for Spinel's bundled packages, `make runtime-pic` in the Spinel source builds it)"
          end
          pl
        end
        links + [runtime]
      end

      # The -fno-common runtime directory, built once and cached.
      # The trailing nc1 versions the build recipe; bump it when the flags change
      def runtime_dir
        if @spinel_dir == ""
          cr = CrossRuntime.new(@tc, @scratch, "macos", "macOS", @rid + "-nc1")
          @spinel_dir = cr.build(cc + " -fno-common", {}, RUNTIMES, "")
        end
        @spinel_dir
      end

      def link(lib, objs, info, exports, out_dir, scratch)
        syms = Apple.exports_file(exports, scratch)

        # Undefined symbols already fail the link (macOS ld defaults to -undefined error)
        shared = File.join(out_dir, "lib" + lib + ".dylib")
        cmd = cc + " -dynamiclib -o " + Util.shq(shared) + " " + objs.map { |o| Util.shq(o) }.join(" ") + " " +
              Util.shq_all(info.libs).join(" ") + " -install_name @rpath/lib" + lib + ".dylib" +
              " -Wl,-exported_symbols_list," + Util.shq(syms)
        raise Error, "failed to link the shared library" unless Util.run(cmd, true)

        # The static library does not export the JNI glue (safe to rewrite the list after the dylib link)
        static = Apple.static_lib(cc, lib, objs, Apple.exports_file(Native.static_exports(exports), scratch), out_dir, scratch, "macOS")
        Native.write_libs(out_dir, lib, info)
        [shared, static]
      end
    end
  end
end
