# Shared utilities: error type, shell quoting, running commands, PATH lookup.
module Spinbind
  # User-facing error; the CLI catches it and prints only the message.
  class Error < StandardError
  end

  module Util
    def self.shq(s)
      "'" + s.gsub("'", "'\\\\''") + "'"
    end

    # Quotes each word; use for words from outside (Spinel or spin output) put into a command.
    def self.shq_all(list)
      list.map { |x| shq(x) }
    end

    # Returns success. quiet discards stdout (stderr is kept).
    def self.run(cmd, quiet)
      $stderr.puts "+ " + cmd if ENV["SPINBIND_VERBOSE"].to_s != ""
      system(quiet ? cmd + " > /dev/null" : cmd)
    end

    # Returns success. Shows stderr minus progress lines ("Wrote ..."); warnings and errors are kept.
    # cmd itself handles stdout redirection.
    def self.run_filtered(cmd, scratch)
      tmp = File.join(scratch, "stderr.txt")
      ok = run(cmd + " 2> " + shq(tmp), false)
      if File.exist?(tmp)
        File.read(tmp).split("\n").each do |line|
          next if line.start_with?("Wrote ")
          # Overridden methods share one return representation across related classes (annotations are ignored).
          # spinbind reports a mismatch with the annotation itself, with the method name, so drop this warning.
          next if line.include?("is overridden in a related class, whose calls share one return representation")
          $stderr.puts line
        end
        File.delete(tmp)
      end
      ok
    end

    # Returns stripped stdout, or nil on failure.
    def self.capture(cmd, scratch)
      tmp = File.join(scratch, "capture.txt")
      ok = run(cmd + " > " + shq(tmp), false)
      out = File.exist?(tmp) ? File.read(tmp).strip : ""
      File.delete(tmp) if File.exist?(tmp)
      ok ? out : nil
    end

    # .NET RID-style architecture name (x64 / arm64).
    def self.arch(scratch)
      m = capture("uname -m", scratch).to_s
      return "arm64" if m == "aarch64" || m == "arm64"
      "x64"
    end

    # Host OS: "linux" / "macos", otherwise lowercased uname -s.
    def self.host_os(scratch)
      s = capture("uname -s", scratch).to_s
      return "macos" if s == "Darwin"
      return "linux" if s == "Linux"
      s.downcase
    end

    # Wraps cmd so it runs under an exclusive lock on lock (serializes concurrent spinbind runs).
    # macOS has no flock command, so fall back to perl's flock, holding the lock while the child runs.
    # Not exec: perl closes fds >= 3 on exec, which would release the lock.
    def self.locked(lock, cmd)
      return "flock " + shq(lock) + " " + cmd if which("flock") != ""
      "perl -MFcntl=:flock -e " +
        shq('open(my $f, ">>", shift) or die "$!\n"; flock($f, LOCK_EX) or die "$!\n"; system(@ARGV); exit($? == 0 ? 0 : 1)') +
        " " + shq(lock) + " " + cmd
    end

    # Finds an executable on PATH; "" if not found.
    def self.which(name)
      ENV["PATH"].to_s.split(":", -1).each do |dir|
        dir = "." if dir == ""
        cand = File.join(dir, name)
        return cand if File.file?(cand) && File.executable?(cand)
      end
      ""
    end

    # Walks up from dir to the directory containing spin.toml; "" if not found.
    def self.find_root(dir)
      d = File.expand_path(dir)
      while true
        return d if File.exist?(File.join(d, "spin.toml"))
        up = File.expand_path("..", d)
        return "" if up == d
        d = up
      end
    end

    def self.mkdir_p(dir)
      return if File.directory?(dir)
      parent = File.dirname(dir)
      mkdir_p(parent) if parent != dir
      Dir.mkdir(dir) unless File.directory?(dir)
    end
  end
end
