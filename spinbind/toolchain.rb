# Locates spinel and the PIC runtime.
#
# spinel:  SPINEL_PATH (executable or its directory), then PATH
# runtime: SPINEL_HDR_DIR, then relative to spinel (same rule as spin)
module Spinbind
  class Toolchain
    attr_reader :spinel, :spin, :runtime_dir

    def self.detect
      Toolchain.new(find_spinel)
    end

    def self.find_spinel
      env = ENV["SPINEL_PATH"].to_s
      if env != ""
        cands = File.directory?(env) ? [File.join(env, "spinel"), File.join(env, "bin", "spinel")] : [env]
        cands.each do |c|
          next unless File.file?(c) && File.executable?(c)
          # Resolve symlinks so spin and the runtime are found next to the real binary.
          return File.symlink?(c) ? File.realpath(c) : File.expand_path(c)
        end
        raise Error, "spinel executable not found at SPINEL_PATH=#{env}"
      end
      found = Util.which("spinel")
      if found == ""
        raise Error, "spinel not found (add it to PATH, or set SPINEL_PATH to the spinel executable or its directory)"
      end
      found = File.realpath(found) if File.symlink?(found)
      File.expand_path(found)
    end

    def initialize(spinel)
      @spinel = spinel
      @spin = find_spin
      @runtime_dir = find_runtime_dir
    end

    # spinel flags (-I etc.) from the project's dependencies, via `spin flags`.
    # Output is space-separated, so paths with spaces are unsupported (as with $(shell spin flags)).
    # The words come from dependencies, so each is quoted to keep shell metacharacters inert.
    def spin_flags(root, scratch)
      tmp = File.join(scratch, "spin_flags.txt")
      cmd = "cd " + Util.shq(root) + " && " + Util.shq(@spin) + " flags > " + Util.shq(tmp)
      raise Error, "`spin flags` failed (check the dependencies in spin.toml)" unless Util.run(cmd, false)
      out = File.read(tmp).strip
      File.delete(tmp)
      Util.shq_all(out.split(" ").reject { |w| w == "" }).join(" ")
    end

    # Detects a forgotten rebuild after updating Spinel: returns spinel / PIC runtime paths older
    # than spinel_rt.h. Allows 60 s of slack for install copy order.
    def stale_parts
      return [] if @runtime_dir == ""
      hdr = File.join(@runtime_dir, "spinel_rt.h")
      limit = File.mtime(hdr).to_i - 60
      parts = [@spinel] + ["libspinel_rt_pic.a", "libspinel_rt_mt_pic.a"].map { |a| File.join(@runtime_dir, a) }
      parts.select { |p| File.exist?(p) && File.mtime(p).to_i < limit }
    end

    # PIC runtime archive, used by the native build.
    def runtime_pic_lib
      raise Error, "Spinel runtime not found (set SPINEL_HDR_DIR to the runtime's lib directory)" if @runtime_dir == ""
      a = File.join(@runtime_dir, "libspinel_rt_pic.a")
      raise Error, "#{a} not found (run `make runtime-pic` in the Spinel source)" unless File.exist?(a)
      a
    end

    private

    # Prefers the spin next to spinel, then PATH.
    def find_spin
      sib = File.join(File.dirname(@spinel), "spin")
      return sib if File.file?(sib) && File.executable?(sib)
      found = Util.which("spin")
      raise Error, "spin not found (put it in the same directory as spinel or in PATH)" if found == ""
      found
    end

    def find_runtime_dir
      env = ENV["SPINEL_HDR_DIR"].to_s
      return env if env != "" && File.exist?(File.join(env, "spinel_rt.h"))
      d = File.dirname(@spinel)
      up = File.expand_path("..", d)
      [File.join(d, "lib"), File.join(up, "lib"), File.join(up, "lib/spinel/lib")].each do |c|
        return c if File.exist?(File.join(c, "spinel_rt.h"))
      end
      ""
    end
  end
end
