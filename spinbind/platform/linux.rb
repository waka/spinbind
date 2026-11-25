# Linux native build rules.
# Each platform class implements rid / cc / compile_flags / link, which Native.build calls in turn.
module Spinbind
  module Platform
    class Linux
      def initialize(scratch)
        @scratch = scratch
        @rid = "linux-" + Util.arch(scratch)
      end

      def scratch
        @scratch
      end

      # Output directory name (same spelling as a .NET RID)
      def rid
        @rid
      end

      # Treated like make's CC: a command with arguments ("ccache cc" works; paths with spaces do not)
      def cc
        ENV["CC"].to_s == "" ? "cc" : ENV["CC"].to_s
      end

      # Compile flags from spinel --print-build, hiding non-exported symbols.
      # --print-build targets executables, so threaded cores get -ftls-model=initial-exec; drop it:
      # a dlopen'd .so (e.g. from C#) cannot fit the runtime's ~600 KB/thread TLS in static TLS.
      # libspinel_rt_mt_pic.a is built without it for the same reason (Spinel's docs/spin.md)
      def compile_flags(info)
        cflags = info.cflags.reject { |f| f.start_with?("-ftls-model=") }
        ["-O2", "-fPIC", "-fvisibility=hidden"] + Util.shq_all(cflags + info.defines) +
          info.includes.map { |i| "-I" + Util.shq(i) }
      end

      # PIC runtime plus the bundled packages' objects
      def runtime_inputs(info)
        raise Error, "spinel build info has no runtime" if info.runtime == ""
        runtime = Native.pic_path(info.runtime)
        unless File.exist?(runtime)
          raise Error, "#{runtime} not found; run `make runtime-pic` in the Spinel source"
        end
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

      def link(lib, objs, info, exports, out_dir, scratch)
        # Shared: export only spb_<lib>_* (version script); -z defs catches undefined symbols
        # at link time instead of at dlopen
        shared = File.join(out_dir, "lib" + lib + ".so")
        # Threaded cores get -z nodelete: the shim's dispatch thread and core Threads cannot be stopped,
        # so dlclose would leave them running unmapped code
        nodelete = info.defines.include?("-DSP_THREADS") ? " -Wl,-z,nodelete" : ""
        vs = File.join(scratch, "exports.map")
        File.write(vs, "{\n  global:\n" + exports.map { |e| "    #{e};\n" }.join + "  local: *;\n};\n")
        cmd = cc + " -shared -o " + Util.shq(shared) + " " + objs.map { |o| Util.shq(o) }.join(" ") + " " +
              Util.shq_all(info.libs).join(" ") + " -Wl,--version-script=" + Util.shq(vs) + " -Wl,--exclude-libs,ALL -Wl,-z,defs" + nodelete
        raise Error, "failed to link the shared library" unless Util.run(cmd, true)

        # Static: merge with the runtime into one relocatable object and localize everything but
        # spb_<lib>_*, so several Spinel libraries can share a binary without runtime symbol clashes
        static = File.join(out_dir, "lib" + lib + ".a")
        combined = File.join(scratch, "combined.o")
        keep = File.join(scratch, "keep.txt")
        File.write(keep, Native.static_exports(exports).join("\n") + "\n")
        [
          cc + " -r -nostdlib -o " + Util.shq(combined) + " " + objs.map { |o| Util.shq(o) }.join(" "),
          "objcopy --keep-global-symbols=" + Util.shq(keep) + " " + Util.shq(combined),
          "rm -f " + Util.shq(static) + " && ar rcs " + Util.shq(static) + " " + Util.shq(combined)
        ].each do |c|
          raise Error, "failed to create the static library" unless Util.run(c, true)
        end

        Native.write_libs(out_dir, lib, info)
        [shared, static]
      end
    end
  end
end
