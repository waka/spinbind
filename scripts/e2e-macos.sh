#!/bin/sh
# macOS で、examples/core と test/e2e/*_core からバインディングを生成し、C のホスト（静的ライブラリ / dylib / dlopen）・
# Rust・Swift・C#・Ruby のアプリで期待出力と比べる（Linux の scripts/e2e.sh の macOS 版）。
#
# CI で 1 回の実行からなるべく多くのことが分かるよう、失敗しても止めずに最後まで続け、失敗した項目を最後に並べる
# （終了コードは 1）。生成したライブラリの診断（otool -L、公開シンボル）も出す。
# コアの生成は並列に、C の後の Rust・Swift・C# も並列に走らせる（出力は段階ごとのログに受けて、終わってから順に表示する）。
# C# は dotnet があれば、Swift は swift があれば、Ruby は ruby があれば実行する。
# iOS は、シミュレーター用のライブラリでリンクした C と Swift のアプリを、iOS シミュレーターの上で動かす（実機用はリンクまで）。
#
# spinel / spin が PATH に無い場合は SPINEL_PATH で場所を指定する。
set -u
cd "$(dirname "$0")/.."
ROOT=$(pwd)
if [ -n "${SPINEL_PATH:-}" ]; then
  d=$SPINEL_PATH; [ -d "$d" ] || d=$(dirname "$d")
  [ -x "$d/bin/spin" ] && d="$d/bin"
  PATH="$d:$PATH"; export PATH
fi
. scripts/apps.sh
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# 失敗した項目はファイルに書く（並列の段階からも集められるように）
: > "$TMP/failed"
fail() {
  echo "e2e: 失敗: $1" >&2
  echo "  $1" >> "$TMP/failed"
}

case "$(uname -m)" in
  arm64) RID=osx-arm64 ;;
  x86_64) RID=osx-x64 ;;
  *) echo "e2e: 未対応の CPU: $(uname -m)" >&2; exit 1 ;;
esac

# 静的ライブラリが spb_ 以外のシンボルを公開していたら失敗にする（C の仮定義（common シンボル）も含めて。
# 公開されたままだと、2 つの Spinel 製ライブラリを静的リンクしたときに衝突したり、黙って共有されたりする）
leak_check() {
  local a=$1 leaked
  leaked=$(nm -gU "$a" | grep -E '^[0-9a-f]+ [A-Z] ' | grep -v ' _spb_')
  if [ -n "$leaked" ]; then
    echo "$leaked" | head -20
    fail "$a が spb_ 以外のシンボルを公開している"
  else
    echo "e2e: $(basename "$(dirname "$a")")/$(basename "$a") の公開シンボルは spb_ だけ ok"
  fi
}

# 生成したネイティブライブラリの診断
diag() {
  local n=$1 lib=$2
  echo "---- $lib ($n/$RID)"
  ls -l "$n/$RID" || true
  otool -L "$n/$RID/lib$lib.dylib" || true
  echo "dylib の公開シンボル:"; nm -gU "$n/$RID/lib$lib.dylib" | head -40 || true
  leak_check "$n/$RID/lib$lib.a"
  echo "$lib.libs: $(cat "$n/$RID/$lib.libs" 2>/dev/null | tr '\n' ' ')"
}

# DIR でコマンドを実行し、標準出力を OUT に書いて EXPECTED と比べる（NAME は失敗の表示用）
check() {
  local name=$1 dir=$2 expected=$3 out; shift 3
  out="$TMP/out_$(echo "$name" | tr -c 'A-Za-z0-9' '_').txt"
  if (cd "$dir" && "$@") > "$out.raw" 2> "$out.err"; then
    tr '\000' ' ' < "$out.raw" > "$out"
    if diff -u "$expected" "$out"; then
      echo "e2e: $name ok"
    else
      echo "---- $name の標準エラー" >&2; tail -20 "$out.err" >&2
      fail "${name}（出力が期待と違う）"
    fi
  else
    echo "---- $name の標準エラー" >&2; tail -40 "$out.err" >&2
    echo "---- $name の標準出力" >&2; tail -20 "$out.raw" >&2
    fail "${name}（終了コードが 0 でない）"
  fi
}

# 全部のコアを並列に生成する。生成できたコアを GENERATED に並べる（できなかったコアの確認は飛ばす）
GENERATED=""
# spinbind の実行ファイルはどのコアでも同じなので、examples/core で 1 回だけビルドし、各コアのディレクトリで直接動かす
gen_all() {
  if ! (cd examples/core && spin build); then
    fail "spinbind のビルド"
    return
  fi
  bin="$ROOT/examples/core/build/bin/spinbind"
  pids=""
  for c in examples/core test/e2e/kinds_core test/e2e/objs_core test/e2e/inh_core test/e2e/blk_core test/e2e/blkt_core \
           test/e2e/cb_core test/e2e/cbt_core test/e2e/thr_core test/e2e/conc_core; do
    (cd "$c" && "$bin") > "$TMP/gen_$(echo "$c" | tr '/' '_').log" 2>&1 &
    pids="$pids $!:$c"
  done
  for p in $pids; do
    pid=${p%%:*}; c=${p#*:}
    echo "---- gen $c"
    if wait "$pid"; then
      cat "$TMP/gen_$(echo "$c" | tr '/' '_').log"
      GENERATED="$GENERATED $c"
    else
      cat "$TMP/gen_$(echo "$c" | tr '/' '_').log"
      fail "$c の生成"
    fi
  done
}

generated() {
  case " $GENERATED " in *" $1 "*) return 0 ;; esac
  return 1
}

# C のホスト: 静的ライブラリと dylib の両方でリンクして実行する
c_host() {
  local name=$1 src=$2 n=$3 lib=$4 expected=$5
  if cc -O1 -Wall -I"$n" "$src" "$n/$RID/lib$lib.a" $(cat "$n/$RID/$lib.libs") -lpthread -o "$TMP/${name}_a"; then
    check "C $name (a)" . "$expected" timeout 120 "$TMP/${name}_a"
  else
    fail "C $name (a) のリンク"
  fi
  if cc -O1 -Wall -I"$n" "$src" -L"$n/$RID" -l"$lib" -Wl,-rpath,"$n/$RID" -lpthread -o "$TMP/${name}_dylib"; then
    check "C $name (dylib)" . "$expected" timeout 120 "$TMP/${name}_dylib"
  else
    fail "C $name (dylib) のリンク"
  fi
}

start=$(date +%s)
gen_all

N="$ROOT/examples/bindings/native"
if generated examples/core; then
  diag "$N" hoge_core
  c_host example examples/app/c/main.c "$N" hoge_core examples/app/c/expected.txt
fi

for c in kinds objs inh blk blkt cb cbt thr conc; do
  generated test/e2e/${c}_core || continue
  CN="$ROOT/test/e2e/${c}_core/bindings/native"
  diag "$CN" "$c"
  [ -f test/e2e/${c}_c/main.c ] && c_host "$c" test/e2e/${c}_c/main.c "$CN" "$c" test/e2e/${c}_c/expected.txt
done

# スレッドを使うコアを、C# と同じく実行時に dlopen で読み込む（dlclose で外れないこと、fork した子での呼び出しも）
TN="$ROOT/test/e2e/thr_core/bindings/native"
if [ -f "$TN/$RID/libthr.dylib" ]; then
  if cc -O1 -Wall -I"$TN" test/e2e/thr_c/dlopen.c -o "$TMP/thr_dl"; then
    check "C threads (dlopen)" . test/e2e/thr_c/expected_dlopen.txt timeout 120 "$TMP/thr_dl" "$TN/$RID/libthr.dylib"
  else
    fail "C threads (dlopen) のビルド"
  fi
fi

# Rust（静的ライブラリをリンクする）
stage_rust() {
if command -v cargo > /dev/null 2>&1; then
  for app in examples/app/rust test/e2e/kinds_rust test/e2e/objs_rust test/e2e/inh_rust test/e2e/thr_rust \
             test/e2e/blk_rust test/e2e/blkt_rust test/e2e/cb_rust test/e2e/cbt_rust; do
    check "Rust $app" "$app" "$app/expected.txt" timeout 600 cargo run -q
  done
else
  echo "e2e: Rust の確認をスキップ（cargo が無い）"
fi
}

stage_swift() {

# Swift（静的ライブラリをリンクする）
if command -v swift > /dev/null 2>&1; then
  for app in $SWIFT_APPS; do
    check "Swift $app" "$app" "$app/expected.txt" timeout 900 swift run -q
  done
else
  echo "e2e: Swift の確認をスキップ（swift が無い）"
fi

# Swift の .xcframework（binaryTarget）: spinbind が macOS の上で作り、Package.swift は macOS ではそれを使う
XCF="examples/bindings/swift/HogeCore/CHogeCore.xcframework"
if [ -d "$XCF" ]; then
  echo "---- $XCF"; find "$XCF" -maxdepth 3 | sort
  cat "$XCF/Info.plist" || true
  echo "e2e: xcframework ok"
else
  fail "xcframework（$XCF が作られていない）"
fi

if command -v swift > /dev/null 2>&1 && [ -d "$XCF" ]; then
  # git の URL で依存する（unsafeFlags を使うパッケージは URL では依存できないので、macOS で使っていないことの確認になる）。
  # パッケージだけを git リポジトリにして、bindings/native が無い状態にする
  REPO="$TMP/HogeCore"
  cp -R examples/bindings/swift/HogeCore "$REPO"
  if (cd "$REPO" && git init -q -b main && git add -A && git -c user.name=e2e -c user.email=e2e@example.invalid commit -q -m bindings); then
    URLAPP="$TMP/urlapp"
    mkdir -p "$URLAPP/Sources/HogeApp"
    cp examples/app/swift/Sources/HogeApp/main.swift "$URLAPP/Sources/HogeApp/"
    cat > "$URLAPP/Package.swift" <<EOF
// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HogeApp",
    dependencies: [.package(url: "file://$REPO", branch: "main")],
    targets: [.executableTarget(name: "HogeApp", dependencies: [.product(name: "HogeCore", package: "HogeCore")])]
)
EOF
    check "Swift (git の URL で依存)" "$URLAPP" examples/app/swift/expected.txt timeout 900 swift run -q
  else
    fail "Swift (git の URL で依存) のリポジトリの準備"
  fi
fi

if command -v xcodebuild > /dev/null 2>&1 && [ -d "$XCF" ]; then
  # Xcode のビルドシステムでビルドする（Xcode のプロジェクトから使うときと同じ経路）
  DD="$TMP/dd"
  if (cd examples/app/swift && xcodebuild build -scheme HogeApp -destination 'platform=macOS' -derivedDataPath "$DD" -quiet > "$TMP/xcodebuild.log" 2>&1); then
    check "Swift (xcodebuild)" . examples/app/swift/expected.txt timeout 120 "$DD/Build/Products/Debug/HogeApp"
  else
    echo "---- xcodebuild のログ" >&2; tail -60 "$TMP/xcodebuild.log" >&2
    fail "Swift (xcodebuild) のビルド"
  fi
else
  echo "e2e: xcodebuild の確認をスキップ（xcodebuild か xcframework が無い）"
fi

}

# iOS: シミュレーター（iossimulator-arm64）用にビルドした C と Swift のアプリを、`xcrun simctl spawn` でシミュレーターの上で動かす。
# 実機用（ios-arm64）はリンクまで確かめる（CI では動かせない）
IOS_MIN=13.0
IOS_SIM_TARGET=arm64-apple-ios$IOS_MIN-simulator
stage_ios() {
if ! command -v xcrun > /dev/null 2>&1 || ! xcrun --sdk iphonesimulator --show-sdk-path > /dev/null 2>&1; then
  echo "e2e: iOS の確認をスキップ（Xcode の iOS シミュレーターの SDK が無い）"
  return
fi
if [ "$(uname -m)" != arm64 ]; then
  echo "e2e: iOS の確認をスキップ（シミュレーター用のライブラリは Apple Silicon の Mac 向けだけ）"
  return
fi
SIM_SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)

# 使えるシミュレーターのうち、最初の iPhone を起動する
xcrun simctl list devices available
UDID=$(xcrun simctl list devices available | grep -E '^ +iPhone' | head -1 | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}')
if [ -z "$UDID" ]; then
  fail "iOS（使える iPhone のシミュレーターが無い）"
  return
fi
echo "e2e: シミュレーター $UDID を起動します"
xcrun simctl boot "$UDID" 2> /dev/null || true
if ! timeout 300 xcrun simctl bootstatus "$UDID" > /dev/null; then
  fail "iOS（シミュレーター $UDID が起動しない）"
  return
fi

# 生成したライブラリの診断（CPU とプラットフォーム。LC_BUILD_VERSION の platform は 2 = iOS、7 = iOS シミュレーター）
for d in "$N" "$ROOT"/test/e2e/*_core/bindings/native; do
  for r in ios-arm64 iossimulator-arm64; do
    for a in "$d/$r"/lib*.a; do
      [ -f "$a" ] || continue
      echo "---- $a"
      lipo -info "$a" || true
      otool -l "$a" | grep -A4 LC_BUILD_VERSION | grep -E 'platform|minos' | sort -u || true
      leak_check "$a"
    done
  done
done

# C: シミュレーター用はリンクして動かし、実機用はリンクだけ
ios_c() {
  local name=$1 src=$2 n=$3 lib=$4 expected=$5
  if xcrun --sdk iphonesimulator clang -target "$IOS_SIM_TARGET" -O1 -Wall -I"$n" "$src" "$n/iossimulator-arm64/lib$lib.a" \
       $(cat "$n/iossimulator-arm64/$lib.libs") -lpthread -o "$TMP/ios_${name}"; then
    check "iOS C $name (シミュレーター)" . "$expected" timeout 300 xcrun simctl spawn "$UDID" "$TMP/ios_${name}"
  else
    fail "iOS C $name (シミュレーター) のリンク"
  fi
  if xcrun --sdk iphoneos clang -target "arm64-apple-ios$IOS_MIN" -O1 -Wall -I"$n" "$src" "$n/ios-arm64/lib$lib.a" \
       $(cat "$n/ios-arm64/$lib.libs") -lpthread -o "$TMP/iosdev_${name}"; then
    echo "e2e: iOS C $name (実機用のリンク) ok"
  else
    fail "iOS C $name (実機用のリンク)"
  fi
}
generated examples/core && ios_c example examples/app/c/main.c "$N" hoge_core examples/app/c/expected.txt
for c in kinds objs inh blk blkt cb cbt thr conc; do
  generated test/e2e/${c}_core || continue
  [ -f test/e2e/${c}_c/main.c ] && ios_c "$c" test/e2e/${c}_c/main.c "$ROOT/test/e2e/${c}_core/bindings/native" "$c" test/e2e/${c}_c/expected.txt
done

# Swift: xcframework（binaryTarget）のシミュレーター用のスライスを使ってビルドし、シミュレーターで動かす
if command -v swift > /dev/null 2>&1; then
  for app in $SWIFT_APPS; do
    sp="$TMP/iosbuild_$(echo "$app" | tr '/' '_')"
    if (cd "$app" && timeout 900 swift build -q --triple "$IOS_SIM_TARGET" --sdk "$SIM_SDK" --scratch-path "$sp") > "$sp.log" 2>&1; then
      bin=$(cd "$app" && swift build --show-bin-path --triple "$IOS_SIM_TARGET" --sdk "$SIM_SDK" --scratch-path "$sp" 2> /dev/null)
      exe=$(find "$bin" -maxdepth 1 -type f -perm -u+x -name '*App' 2> /dev/null | head -1)
      if [ -n "$exe" ]; then
        check "iOS Swift $app (シミュレーター)" . "$app/expected.txt" timeout 300 xcrun simctl spawn "$UDID" "$exe"
      else
        echo "bin: $bin" >&2; ls "$sp" "$bin" 2>&1 | head -40 >&2
        fail "iOS Swift ${app}（実行ファイルが見つからない）"
      fi
    else
      echo "---- iOS Swift $app のビルドのログ" >&2; tail -60 "$sp.log" >&2
      fail "iOS Swift $app (シミュレーター) のビルド"
    fi
  done
else
  echo "e2e: iOS の Swift の確認をスキップ（swift が無い）"
fi

# Xcode のビルドシステムで、iOS（実機・シミュレーター）向けにビルドできること（Xcode のプロジェクトから使うときと同じ経路）。
# シミュレーターは起動したものを指定する（Xcode でシミュレーターを選んで実行するときと同じく、この Mac の CPU（arm64）向けだけをビルドする）。
# generic/platform=iOS Simulator は x86_64 も作ろうとするが、シミュレーター用のライブラリは arm64 だけなのでリンクできない（README の「モバイル向け（アルファ版）」）
if command -v xcodebuild > /dev/null 2>&1; then
  for dest in "platform=iOS Simulator,id=$UDID" "generic/platform=iOS"; do
    if (cd examples/app/swift && xcodebuild build -scheme HogeApp -destination "$dest" -derivedDataPath "$TMP/dd_ios" -quiet \
          CODE_SIGNING_ALLOWED=NO > "$TMP/xcodebuild_ios.log" 2>&1); then
      echo "e2e: iOS Swift (xcodebuild, $dest) ok"
    else
      echo "---- xcodebuild ($dest) のログ" >&2; tail -60 "$TMP/xcodebuild_ios.log" >&2
      fail "iOS Swift (xcodebuild, $dest) のビルド"
    fi
  done
fi

xcrun simctl shutdown "$UDID" > /dev/null 2>&1 || true
}

# C#（dylib を出力ディレクトリにコピーして DllImport で読み込む）
stage_csharp() {
if command -v dotnet > /dev/null 2>&1 && dotnet --list-sdks 2>/dev/null | grep -q '^10\.'; then
  for app in $CSHARP_APPS; do
    check "C# $app" "$app" "$app/expected.txt" timeout 600 dotnet run
  done
else
  echo "e2e: C# の確認をスキップ（.NET 10 SDK が無い）"
fi
}

# Ruby（dylib を ffi gem で読み込む）。ffi gem が無ければ ~/.cache/spinbind/ruby-gems に入れる
stage_ruby() {
if ! command -v ruby > /dev/null 2>&1; then
  echo "e2e: Ruby の確認をスキップ（ruby が無い）"
  return
fi
if ! ruby -e 'require "ffi"' > /dev/null 2>&1; then
  gems="${XDG_CACHE_HOME:-$HOME/.cache}/spinbind/ruby-gems/$(ruby -e 'print RUBY_ENGINE, "-", RbConfig::CONFIG["ruby_version"]')"
  GEM_HOME=$gems; GEM_PATH="$gems:$(ruby -e 'print Gem.path.join(":")')"; export GEM_HOME GEM_PATH
  ruby -e 'require "ffi"' > /dev/null 2>&1 || gem install ffi --no-document || fail "ffi gem のインストール"
fi
ruby -v
for app in $RUBY_APPS; do
  case "$app" in
    examples/*) lib="$ROOT/examples/bindings/ruby/lib" ;;
    *) lib="$ROOT/$(dirname "$app")/$(basename "$app" _ruby)_core/bindings/ruby/lib" ;;
  esac
  check "Ruby $app" "$app" "$app/expected.txt" timeout 600 ruby -I "$lib" main.rb
done
}

pids=""
for s in rust swift csharp ruby ios; do
  (stage_$s) > "$TMP/stage_$s.log" 2>&1 &
  pids="$pids $!:$s"
done
for p in $pids; do
  pid=${p%%:*}; s=${p#*:}
  wait "$pid" || fail "$s の段階が異常終了した"
  echo "---- $s"
  cat "$TMP/stage_$s.log"
done
echo "e2e: $(( $(date +%s) - start )) 秒"

if [ -s "$TMP/failed" ]; then
  echo "e2e: 失敗した項目:" >&2
  cat "$TMP/failed" >&2
  exit 1
fi
echo "e2e: all ok"
