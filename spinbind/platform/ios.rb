# iOS 向けのネイティブビルド規則（macOS の上で Xcode の clang を使ってクロスビルドする）。
#
# - 実機用（ios-arm64）とシミュレーター用（iossimulator-arm64。Apple Silicon の Mac の上のもの）の 2 つを作る。
#   Intel の Mac の上のシミュレーター（x86_64）は対象にしない
# - iOS のアプリは自前の動的ライブラリを基本的に使わない（使うなら .framework に入れる必要がある）ので、作るのは静的ライブラリだけ。
#   macOS と同じく、ランタイムごと 1 つの再配置可能オブジェクトにまとめ、公開するもの以外をローカルにする
# - Spinel のランタイムは、Spinel のソースから iOS の SDK でクロスビルドしてキャッシュする（CrossRuntime）
# - 最小の iOS の版は MIN_VERSION（生成する Package.swift の platforms と同じ）
module Spinbind
  module Platform
    class Ios
      MIN_VERSION = "13.0"
      RUNTIMES = ["libspinel_rt_pic.a", "libspinel_rt_mt_pic.a"]

      def initialize(tc, scratch, simulator)
        @scratch = scratch
        sdk = simulator ? "iphonesimulator" : "iphoneos"
        @rid = simulator ? "iossimulator-arm64" : "ios-arm64"
        @label = simulator ? "iOS シミュレーター" : "iOS"
        if Util.capture("xcrun --sdk " + sdk + " --show-sdk-path", scratch).to_s == ""
          raise Error, "#{@label} 向けのビルドには Xcode（#{sdk} の SDK）が必要です（xcrun --sdk #{sdk} --show-sdk-path が失敗しました）"
        end
        @cc = "xcrun --sdk " + sdk + " clang -target arm64-apple-ios" + MIN_VERSION + (simulator ? "-simulator" : "")
        cr = CrossRuntime.new(tc, scratch, "ios", @label + " ", @rid + "-" + MIN_VERSION)
        @spinel_dir = cr.build(@cc, {}, RUNTIMES, "")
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

      # macOS と同じく公開シンボル以外は隠す。ヘッダはランタイムと同じソースのもの（キャッシュの lib/）を使う。
      # clang は Spinel のランタイムのヘッダに多くの警告（コメント中の /* など）を出すが、spinbind では直せないので出さない
      def compile_flags(info)
        lib = File.join(@spinel_dir, "lib")
        cflags = info.cflags.reject { |f| f.start_with?("-ftls-model=") }
        ["-O2", "-fPIC", "-fvisibility=hidden", "-w"] + cflags + info.defines +
          ["-I" + Util.shq(lib), "-I" + Util.shq(File.join(lib, "regexp"))]
      end

      def runtime_inputs(info)
        unless info.links.empty?
          err = Native.carried_c_error(info.links, @rid)
          raise err unless err.nil?
          raise Error, "iOS 向けビルドは、Spinel 同梱のパッケージの C（#{info.links.map { |l| File.basename(l) }.join(", ")}）にまだ対応していません" \
                       "（[spinbind] platforms から ios を外せば、ほかのプラットフォーム向けはビルドできます）"
        end
        name = info.defines.include?("-DSP_THREADS") ? "libspinel_rt_mt_pic.a" : "libspinel_rt_pic.a"
        [File.join(@spinel_dir, "lib", name)]
      end

      # 静的ライブラリを作る。作ったファイルのパスを返す
      def link(lib, objs, info, exports, out_dir, scratch)
        syms = File.join(scratch, "exports.txt")
        File.write(syms, exports.map { |e| "_" + e }.join("\n") + "\n")
        static = File.join(out_dir, "lib" + lib + ".a")
        combined = File.join(scratch, "combined.o")
        # clang 経由で ld -r を呼ぶ（-target から CPU とプラットフォームが決まる）。-r ではシステムライブラリはつながない
        [
          @cc + " -r -nostdlib -o " + Util.shq(combined) + " " + objs.map { |o| Util.shq(o) }.join(" ") +
            " -Wl,-exported_symbols_list," + Util.shq(syms),
          "rm -f " + Util.shq(static) + " && xcrun ar rcs " + Util.shq(static) + " " + Util.shq(combined)
        ].each do |c|
          raise Error, "#{@label} 向けの静的ライブラリの作成に失敗しました" unless Util.run(c, true)
        end
        # 静的リンクする側が追加でリンクすべきシステムライブラリ（1 行 1 フラグ）
        File.write(File.join(out_dir, lib + ".libs"), info.libs.join("\n") + "\n")
        [static]
      end
    end
  end
end
