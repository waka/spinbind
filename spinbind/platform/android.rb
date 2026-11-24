# Android 向けのネイティブビルド規則（Linux か macOS の上で、Android NDK の clang を使ってクロスビルドする）。
#
# - 実機用（android-arm64。ABI は arm64-v8a）とエミュレーター用（android-x64。ABI は x86_64）の 2 つを作る
# - Android のアプリは System.loadLibrary で .so を読むので、作るのは共有ライブラリだけ
# - NDK の場所は ANDROID_NDK_HOME か ANDROID_NDK_ROOT で指定する（GitHub Actions の ubuntu ランナーは ANDROID_NDK_HOME が入っている）
# - Spinel のランタイムは、Spinel のソースから NDK でクロスビルドしてキャッシュする（CrossRuntime）
# - 最小の API レベルは API_LEVEL（Android 14）。Spinel のランタイムは、これより前の bionic に無い関数
#   （backtrace は 33、statx は 30、__freadahead は 34 から）を使う
module Spinbind
  module Platform
    class Android
      API_LEVEL = "34"
      RUNTIMES = ["libspinel_rt_pic.a", "libspinel_rt_mt_pic.a"]
      # bionic では libc に入っていて、別のライブラリとしては無いもの
      DROP_LIBS = ["-lpthread", "-lrt"]

      # arm64 は実機用、x64 はエミュレーター用
      def initialize(tc, scratch, arch)
        @scratch = scratch
        @rid = "android-" + arch
        @label = arch == "arm64" ? "Android（arm64-v8a）" : "Android（x86_64）"
        triple = arch == "arm64" ? "aarch64-linux-android" : "x86_64-linux-android"
        @cc = Util.shq(File.join(Android.toolchain_bin(scratch), triple + API_LEVEL + "-clang"))
        # key の末尾の c1 はビルド方法の版（指定を変えたら上げる）
        cr = CrossRuntime.new(tc, scratch, "android", @label + " ", @rid + "-" + API_LEVEL + "-c1")
        @spinel_dir = cr.build(@cc, {}, RUNTIMES, "")
      end

      # NDK の clang などがあるディレクトリ。NDK が見つからなければエラーにする
      def self.toolchain_bin(scratch)
        ndk = ENV["ANDROID_NDK_HOME"].to_s
        ndk = ENV["ANDROID_NDK_ROOT"].to_s if ndk == ""
        if ndk == ""
          raise Error, "Android 向けのビルドには Android NDK が必要です（ANDROID_NDK_HOME か ANDROID_NDK_ROOT に NDK のディレクトリを指定してください）"
        end
        # macOS 用の NDK は、Apple Silicon でも darwin-x86_64 の下にユニバーサルバイナリを置いている
        host = Util.host_os(scratch) == "macos" ? "darwin-x86_64" : "linux-x86_64"
        bin = File.join(ndk, "toolchains", "llvm", "prebuilt", host, "bin")
        unless File.exist?(File.join(bin, "aarch64-linux-android" + API_LEVEL + "-clang"))
          raise Error, "Android NDK の clang（API #{API_LEVEL} 向け）が見つかりません（#{bin}）。NDK r26 以降を使ってください"
        end
        bin
      end

      # 出力先ディレクトリ名（.NET の RID と同じ表記）
      def rid
        @rid
      end

      # 作業ディレクトリ（オブジェクトなどの中間生成物を置く）
      def scratch
        @scratch
      end

      def cc
        @cc
      end

      # Linux と同じく公開シンボル以外は隠す。ヘッダはランタイムと同じソースのもの（キャッシュの lib/）を使う。
      # -ftls-model=initial-exec は外す（Linux と同じ理由。System.loadLibrary も dlopen で読み込む）。
      # clang は Spinel のランタイムのヘッダに多くの警告（コメント中の /* など）を出すが、spinbind では直せないので出さない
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
          raise Error, "Android 向けビルドは、Spinel 同梱のパッケージの C（#{info.links.map { |l| File.basename(l) }.join(", ")}）にまだ対応していません" \
                       "（[spinbind] platforms から android を外せば、ほかのプラットフォーム向けはビルドできます）"
        end
        name = info.defines.include?("-DSP_THREADS") ? "libspinel_rt_mt_pic.a" : "libspinel_rt_pic.a"
        [File.join(@spinel_dir, "lib", name)]
      end

      # 共有ライブラリを作る。公開するもの・未解決シンボルの検出・dlclose の扱いは Linux と同じ。
      # ページの大きさは NDK r28 以降の既定（16 KB。Google Play が求める）に任せず、古い NDK でも同じになるよう指定する
      def link(lib, objs, info, exports, out_dir, scratch)
        shared = File.join(out_dir, "lib" + lib + ".so")
        nodelete = info.defines.include?("-DSP_THREADS") ? " -Wl,-z,nodelete" : ""
        vs = File.join(scratch, "exports.map")
        File.write(vs, "{\n  global:\n" + exports.map { |e| "    #{e};\n" }.join + "  local: *;\n};\n")
        libs = info.libs.reject { |l| DROP_LIBS.include?(l) }
        cmd = @cc + " -shared -o " + Util.shq(shared) + " " + objs.map { |o| Util.shq(o) }.join(" ") + " " +
              Util.shq_all(libs).join(" ") + " -Wl,--version-script=" + Util.shq(vs) + " -Wl,--exclude-libs,ALL -Wl,-z,defs" +
              " -Wl,-z,max-page-size=16384" + nodelete
        raise Error, "#{@label} 向けの共有ライブラリのリンクに失敗しました" unless Util.run(cmd, true)
        [shared]
      end
    end
  end
end
