# Builds the Spinel runtime for spinbind from Spinel's source and caches it
# (Windows: mingw-w64 from Linux; iOS: Xcode clang from macOS; macOS: rebuilt with -fno-common).
#
# - A snapshot of the source including uncommitted changes (git stash create) is extracted to a
#   scratch directory and built with `make CC=<cc> lib/<runtime>...`; the work tree is untouched
# - Cache: <XDG_CACHE_HOME>/spinbind/spinel-<kind>/<first 16 chars of tree>-<key>/, keeping only lib/
# - Concurrent spinbind runs (other cores, CI) take a lock for snapshot and build, use per-process
#   work directories, and only trust entries whose .complete marker was written last
module Spinbind
  module Platform
    class CrossRuntime
      # Entries kept per kind and key, newest first (~20 MB each; a few spare so switching branches avoids rebuilds)
      CACHE_KEEP = 3

      # kind names the cache directory (spinel-<kind>); key distinguishes compilers and build recipes
      def initialize(tc, scratch, kind, label, key)
        @tc = tc
        @scratch = scratch
        @kind = kind
        @label = label
        @key = key
      end

      # Returns the runtime directory (containing lib/).
      # cc is passed to make (@LIB@ becomes the extracted lib/); files are extra lib/ files (name => body);
      # legacy is an obsolete cache key to delete ("" for none)
      def build(cc, files, runtimes, legacy)
        src = File.expand_path("..", @tc.runtime_dir)
        unless File.exist?(File.join(src, "Makefile")) && File.directory?(File.join(src, ".git"))
          raise Error, "Spinel source (git repository) to build the runtime for #{@label} not found (#{src})"
        end
        cache = ENV["XDG_CACHE_HOME"].to_s
        cache = File.join(ENV["HOME"].to_s, ".cache") if cache == ""
        # Snapshot including uncommitted changes (empty output when clean). git stash create takes the
        # repository's index lock, so serialize it across concurrent runs. Never fall back to HEAD on
        # failure: that would silently drop uncommitted changes
        Util.mkdir_p(File.join(cache, "spinbind"))
        lock = File.join(cache, "spinbind", "spinel-stash.lock")
        # Refresh the index first: when file times disagree with it (e.g. a repo restored from CI cache),
        # the first git stash create fails silently with status 1. The refresh exits 1 on dirty files, so ignore it
        git = "git -C " + Util.shq(src)
        commit = Util.capture(Util.locked(lock, "sh -c " + Util.shq(git + " update-index -q --refresh > /dev/null 2>&1; " + git + " stash create")), @scratch)
        raise Error, "failed to snapshot the Spinel source (git -C #{src} stash create)" if commit.nil?
        commit = "HEAD" if commit == ""
        tree = Util.capture("git -C " + Util.shq(src) + " rev-parse " + Util.shq(commit + "^{tree}"), @scratch)
        raise Error, "failed to get the Spinel source revision" if tree.nil? || tree == ""
        dir = File.join(cache, "spinbind", "spinel-" + @kind, tree[0, 16] + "-" + @key)
        # Rebuild entries without .complete (interrupted builds, old ones missing runtimes)
        return dir if ready?(dir, runtimes)

        Util.mkdir_p(File.dirname(dir))
        puts "spinbind: building the Spinel runtime for #{@label} (first time only; waits if another process is building it): #{dir}"
        tmp = dir + ".tmp." + Process.pid.to_s
        tmp_lib = File.join(tmp, "lib")
        log = File.join(@scratch, "spinel-#{@kind}-build.log")
        lines = [
          "set -e",
          # Another process may have finished while we waited for the lock
          "[ -f " + Util.shq(File.join(dir, ".complete")) + " ] && exit 0",
          "rm -rf " + Util.shq(tmp) + " && mkdir -p " + Util.shq(tmp),
          "git -C " + Util.shq(src) + " archive " + Util.shq(commit) + " > " + Util.shq(tmp + ".tar"),
          "tar -x -C " + Util.shq(tmp) + " -f " + Util.shq(tmp + ".tar") + " && rm -f " + Util.shq(tmp + ".tar"),
        ]
        # name may include subdirectories (e.g. dir/name.h)
        files.each do |name, body|
          f = File.join(@scratch, name.gsub("/", "__"))
          File.write(f, body)
          dest = File.join(tmp_lib, name)
          lines.push("mkdir -p " + Util.shq(File.dirname(dest)) + " && cp " + Util.shq(f) + " " + Util.shq(dest))
        end
        # -k: keep going so one CI run logs every file that fails to compile
        lines.push("make -C " + Util.shq(tmp) + " -k -j4 NO_CCACHE=1 CC=" + Util.shq(cc.gsub("@LIB@", Util.shq(tmp_lib))) +
                   " " + runtimes.map { |r| "lib/" + r }.join(" ") + " > " + Util.shq(log) + " 2>&1")
        # Only lib/ (archives and headers) is needed; delete the rest to save space
        lines.push("find " + Util.shq(tmp) + " -mindepth 1 -maxdepth 1 ! -name lib -exec rm -rf {} +")
        lines.push("touch " + Util.shq(File.join(tmp, ".complete")))
        lines.push("rm -rf " + Util.shq(dir) + " && mv " + Util.shq(tmp) + " " + Util.shq(dir))
        script = File.join(@scratch, "spinel-#{@kind}-build.sh")
        File.write(script, lines.join("\n") + "\n")
        unless Util.run(Util.locked(File.join(File.dirname(dir), ".lock"), "sh " + Util.shq(script)), true)
          Util.run("rm -rf " + Util.shq(tmp) + " " + Util.shq(tmp + ".tar"), true)
          # Surface error lines and the log tail so CI logs alone show the cause
          if File.exist?(log)
            Util.run("grep -E 'error:' " + Util.shq(log) + " | sort -u | head -60 >&2", false)
            Util.run("tail -20 " + Util.shq(log) + " >&2", false)
          end
          raise Error, "failed to build the runtime for #{@label} (log: #{log})"
        end
        prune(dir, legacy)
        dir
      end

      # Usable only with the .complete marker and every requested runtime present
      def ready?(dir, runtimes)
        File.exist?(File.join(dir, ".complete")) && runtimes.all? { |r| File.exist?(File.join(dir, "lib", r)) }
      end

      # Names are "<16-char tree>-<key>"; match the key exactly (a suffix match could hit another key
      # ending the same way). Such directories are only created by the final mv (in-progress ones are
      # .tmp.<pid>), so old entries without a marker are safe to delete too
      def prune(dir, legacy)
        parent = File.dirname(dir)
        name = File.basename(dir)
        suffix = name[16, name.length - 16]
        if legacy != ""
          Dir.children(parent).each do |c|
            if c.length == 17 + legacy.length && c[16, c.length - 16] == "-" + legacy && File.directory?(File.join(parent, c))
              Util.run("rm -rf " + Util.shq(File.join(parent, c)), true)
            end
          end
        end
        olds = Dir.children(parent).select do |c|
          c != name && c.length == name.length && c[16, c.length - 16] == suffix && File.directory?(File.join(parent, c))
        end
        olds = olds.sort_by { |c| -File.mtime(File.join(parent, c)).to_i }
        olds.drop(CACHE_KEEP - 1).each do |c|
          Util.run("rm -rf " + Util.shq(File.join(parent, c)), true)
        end
      end
    end
  end
end
