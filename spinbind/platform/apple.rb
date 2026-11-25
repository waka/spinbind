# Build helpers shared by macOS and iOS.
#
# - Only spb_<lib>_* is exported (-exported_symbols_list; Mach-O C symbols carry a leading _)
# - Static libraries merge the objects and runtime into one relocatable object with ld -r, which
#   makes symbols missing from -exported_symbols_list private extern, i.e. local (like Linux's
#   objcopy --keep-global-symbols). Several Spinel libraries can then be linked into one app
#   without runtime symbol clashes
module Spinbind
  module Platform
    module Apple
      # Writes the exported symbol list and returns its path
      def self.exports_file(exports, scratch)
        syms = File.join(scratch, "exports.txt")
        File.write(syms, exports.map { |e| "_" + e }.join("\n") + "\n")
        syms
      end

      # Builds lib<lib>.a and returns its path. ld -r is invoked through cc (clang) so its -target
      # flags pick the CPU and platform; -r links no system libraries. what names the target in errors
      def self.static_lib(cc, lib, objs, syms, out_dir, scratch, what)
        static = File.join(out_dir, "lib" + lib + ".a")
        combined = File.join(scratch, "combined.o")
        [
          cc + " -r -nostdlib -o " + Util.shq(combined) + " " + objs.map { |o| Util.shq(o) }.join(" ") +
            " -Wl,-exported_symbols_list," + Util.shq(syms),
          "rm -f " + Util.shq(static) + " && xcrun ar rcs " + Util.shq(static) + " " + Util.shq(combined)
        ].each do |c|
          raise Error, "failed to create the static library for #{what}" unless Util.run(c, true)
        end
        static
      end
    end
  end
end
