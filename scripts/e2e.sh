#!/bin/sh
# 結合テスト（Linux）。examples/core と test/e2e/*_core からバインディングを生成し、C のホスト（共有 / 静的ライブラリ /
# dlopen）・Rust・C#・Swift・Ruby のアプリで期待出力と比べる。
# WSL で Windows の実行ファイルを起動できる場合は、Windows 用 DLL も C のホストで確認する。
# C# は .NET 10 SDK（WSL、または WSL 相互運用で Windows 側）があれば実行する。
# Windows 側に cargo があれば、Rust のアプリも Windows（msvc ターゲット）で実行する。
# rustup に x86_64-pc-windows-gnu ターゲットがあれば、Linux から Windows 向けにクロスビルドして実行する。
# Swift は swift（swiftly で入れたものなら ~/.local/share/swiftly）があれば実行する。
# Ruby は ruby があれば実行する（ffi gem が無ければ ~/.cache/spinbind/ruby-gems に入れる）。
# Kotlin は kotlinc と java があれば、JVM で実行する（生成には JDK の jni.h が要る。JAVA_HOME か PATH の javac から探す）。
# Android は NDK（ANDROID_NDK_HOME か ANDROID_NDK_ROOT）があれば、Kotlin を生成するコアを Android 向けに生成してリンクまで確かめる
# （android）。adb でつないだ端末があれば、その上で C と Kotlin のアプリを動かす（android-run。全部を流すときは含めない）。
#
#   scripts/e2e.sh              全部（gen → c → 残りの段階を並列に）
#   scripts/e2e.sh STAGE...     指定した段階だけを順に（CI はジョブごとに 1 つずつ）
#
# 段階: gen（全部のコアを並列に生成）、c、rust、rust-win、rust-xgnu、csharp、swift、ruby、kotlin、android、android-run。
# gen と android 以外は、生成済みのバインディングを使う（android は Spinel のソースと spinbind の実行ファイルが要る）。
#
# spinel / spin が PATH に無い場合は SPINEL_PATH で場所を指定する。
set -eu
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

# 生成するコア
CORES="examples/core test/e2e/kinds_core test/e2e/objs_core test/e2e/inh_core test/e2e/thr_core test/e2e/blk_core test/e2e/blkt_core test/e2e/cb_core test/e2e/cbt_core test/e2e/conc_core"
RID="linux-$(uname -m | sed 's/x86_64/x64/; s/aarch64/arm64/')"
MINGW=$(command -v x86_64-w64-mingw32-gcc-posix || true)
WSL=""
[ -e /proc/sys/fs/binfmt_misc/WSLInterop ] && WSL=1

# DIR でコマンドを実行し、標準出力を OUT に書く（Windows の CR を除き、NUL を空白にする）。
# パイプにすると左側の終了コードが捨てられ、出力を出し終えた後のハングや異常終了を見逃すので、
# 一度ファイルに受けてから終了コードを確かめる
run_in() {
  local dir=$1 out=$2; shift 2
  if ! (cd "$dir" && "$@") > "$out.raw"; then
    echo "e2e: 失敗しました（$dir で $*）" >&2
    exit 1
  fi
  tr -d '\r' < "$out.raw" | tr '\000' ' ' > "$out"
}

# DIR で実行した出力を EXPECTED と比べる（NAME は表示用。一時ファイルの名前にも使うので、並列の段階どうしで重ならない）
check() {
  local name=$1 dir=$2 expected=$3 out; shift 3
  out="$TMP/out_$(echo "$name" | tr -c 'A-Za-z0-9' '_').txt"
  run_in "$dir" "$out" "$@"
  diff -u "$expected" "$out"
  echo "e2e: $name ok"
}

# ---- gen: 全部のコアを並列に生成する（Windows 用ランタイムのビルドは spinbind が flock で 1 つずつにする） ----
# spinbind の実行ファイルはどのコアでも同じなので、examples/core で 1 回だけビルドし、各コアのディレクトリで直接動かす
# （spin run spinbind はコアごとに spinbind をビルドし直し、それが 1 回 1 分ほどかかる。生成そのものは数秒）
stage_gen() {
  (cd examples/core && spin build)
  bin="$ROOT/examples/core/build/bin/spinbind"
  pids=""
  for c in $CORES; do
    log="$TMP/gen_$(echo "$c" | tr '/' '_').log"
    (cd "$c" && "$bin") > "$log" 2>&1 &
    pids="$pids $!:$c"
  done
  bad=""
  for p in $pids; do
    pid=${p%%:*}; c=${p#*:}
    if ! wait "$pid"; then bad="$bad $c"; fi
  done
  for c in $CORES; do
    echo "---- gen $c"
    cat "$TMP/gen_$(echo "$c" | tr '/' '_').log"
  done
  if [ -n "$bad" ]; then
    echo "e2e: 生成に失敗しました:$bad" >&2
    exit 1
  fi
  echo "e2e: gen ok"
}

# C のホストを静的ライブラリと共有ライブラリの両方でリンクして実行する
c_both() {
  local name=$1 src=$2 n=$3 lib=$4 expected=$5
  cc -O1 -Wall -I"$n" "$src" "$n/$RID/lib$lib.a" $(cat "$n/$RID/$lib.libs") -lpthread -o "$TMP/${name}_a"
  cc -O1 -Wall -I"$n" "$src" -L"$n/$RID" -l"$lib" -Wl,-rpath,"$n/$RID" -lpthread -o "$TMP/${name}_so"
  check "C $name (a)" . "$expected" timeout 120 "$TMP/${name}_a"
  check "C $name (so)" . "$expected" timeout 120 "$TMP/${name}_so"
}

# Windows の DLL を C のホストで（WSL の相互運用で .exe を起動できるときだけ）
c_win() {
  local name=$1 src=$2 n=$3 lib=$4 expected=$5 d
  d="$TMP/win_$name"
  mkdir -p "$d"
  "$MINGW" -O1 -I"$n" "$src" "$n/win-x64/lib$lib.dll.a" -static -o "$d/$name.exe"
  cp "$n/win-x64/$lib.dll" "$d/"
  check "C $name (Windows DLL)" "$d" "$expected" timeout 120 "./$name.exe"
}

# ---- c: C のホスト。examples、オブジェクト・継承・ブロック・Proc・スレッドを使うコア ----
stage_c() {
  N="$ROOT/examples/bindings/native"
  c_both example examples/app/c/main.c "$N" hoge_core examples/app/c/expected.txt
  for c in objs inh blk blkt cb cbt thr conc; do
    c_both "$c" test/e2e/${c}_c/main.c "$ROOT/test/e2e/${c}_core/bindings/native" "$c" test/e2e/${c}_c/expected.txt
  done
  # スレッドを使うコアを、C# と同じく実行時に dlopen で読み込む（static TLS に頼らないビルドになっていること、
  # dlclose で外れないこと、fork した子での呼び出し）
  TN="$ROOT/test/e2e/thr_core/bindings/native"
  cc -O1 -Wall -I"$TN" test/e2e/thr_c/dlopen.c -ldl -o "$TMP/thr_dl"
  check "C threads (dlopen)" . test/e2e/thr_c/expected_dlopen.txt timeout 120 "$TMP/thr_dl" "$TN/$RID/libthr.so"
  if [ -n "$MINGW" ] && [ -n "$WSL" ] && [ -f "$N/win-x64/hoge_core.dll" ]; then
    c_win example examples/app/c/main.c "$N" hoge_core examples/app/c/expected.txt
    c_win thr test/e2e/thr_c/main.c "$TN" thr test/e2e/thr_c/expected.txt
    c_win conc test/e2e/conc_c/main.c "$ROOT/test/e2e/conc_core/bindings/native" conc test/e2e/conc_c/expected.txt
    # C# と同じく実行時に LoadLibrary で読み込み、FreeLibrary しても外れないこと
    "$MINGW" -O1 -Wall -I"$TN" test/e2e/thr_c/loadlib.c -static -o "$TMP/win_thr/loadlib.exe"
    check "C threads (Windows LoadLibrary)" "$TMP/win_thr" test/e2e/thr_c/expected_loadlib.txt timeout 120 ./loadlib.exe
  else
    echo "e2e: Windows DLL の確認をスキップ（DLL・mingw-w64・WSL 相互運用のいずれかが無い）"
  fi
}

# ---- rust: Linux の Rust のアプリ（静的ライブラリをリンクする） ----
stage_rust() {
  for app in $RUST_APPS; do
    check "Rust $app" "$app" "$app/expected.txt" timeout 600 cargo run -q
  done
}

# Windows 側で動かすアプリ（C# / Rust）は、Windows の一時ディレクトリへコピーして実行する
# （Windows のツールは WSL のファイルシステム上だと遅く不安定なので）。並列の段階より前に 1 回だけ用意する
WINROOT=""
prepare_windows() {
  [ -n "$WINROOT" ] && return 0
  if [ -n "$WSL" ] && [ -f "$ROOT/examples/bindings/native/win-x64/hoge_core.dll" ]; then
    WTEMP=$(wslpath "$(cmd.exe /c 'echo %TEMP%' 2>/dev/null | tr -d '\r')")
    WINROOT="$WTEMP/spinbind-e2e"
    rm -rf "$WINROOT"
    scripts/export-windows-check.sh "$WINROOT" > /dev/null
  fi
}

# ---- rust-win: Windows 側の cargo.exe（既定の msvc ターゲット）で、DLL を raw-dylib で使う ----
stage_rust_win() {
  prepare_windows
  WCARGO=""
  if [ -n "$WINROOT" ]; then
    p=$(cmd.exe /c 'where cargo.exe' 2>/dev/null | tr -d '\r' | head -1)
    [ -n "$p" ] && WCARGO=$(wslpath "$p")
  fi
  if [ -z "$WCARGO" ]; then
    echo "e2e: Rust（Windows）の確認をスキップ（DLL・WSL 相互運用・Windows 側の cargo のいずれかが無い）"
    return 0
  fi
  for app in $WIN_RUST_APPS; do
    check "Rust (Windows) $app" "$WINROOT/$app" "$app/expected.txt" "$WCARGO" run -q
  done
}

# ---- rust-xgnu: Linux から Windows 向けにクロスビルド（gnu ターゲット）して、WSL の相互運用で実行する ----
stage_rust_xgnu() {
  if [ -z "$WSL" ] || ! [ -f "$ROOT/examples/bindings/native/win-x64/hoge_core.dll" ] || ! command -v rustup > /dev/null 2>&1 ||
     ! rustup target list --installed 2>/dev/null | grep -qx x86_64-pc-windows-gnu; then
    echo "e2e: Rust（Linux から Windows 向け）の確認をスキップ（DLL・WSL 相互運用・rustup の x86_64-pc-windows-gnu ターゲットのいずれかが無い）"
    return 0
  fi
  for app in $WIN_RUST_APPS; do
    (cd "$app" && cargo build -q --target x86_64-pc-windows-gnu)
    d="$app/target/x86_64-pc-windows-gnu/debug"
    exe=$(sed -n 's/^name = "\(.*\)"$/\1/p' "$app/Cargo.toml" | head -1).exe
    check "Rust (Linux -> Windows gnu) $app" "$d" "$app/expected.txt" timeout 120 "./$exe"
  done
}

# ---- csharp: WSL の dotnet があればそれを、無ければ WSL の相互運用で Windows 側の dotnet.exe を使う ----
stage_csharp() {
  DOTNET=""
  if command -v dotnet > /dev/null 2>&1; then
    DOTNET=dotnet
    CSROOT="$ROOT"
  else
    prepare_windows
    if [ -n "$WINROOT" ] && [ -x "/mnt/c/Program Files/dotnet/dotnet.exe" ] &&
       "/mnt/c/Program Files/dotnet/dotnet.exe" --list-sdks 2>/dev/null | grep -q '^10\.'; then
      DOTNET="/mnt/c/Program Files/dotnet/dotnet.exe"
      CSROOT="$WINROOT"
    fi
  fi
  if [ -z "$DOTNET" ]; then
    echo "e2e: C# の確認をスキップ（.NET 10 SDK が無い）"
    return 0
  fi
  for app in $CSHARP_APPS; do
    check "C# $app" "$CSROOT/$app" "$app/expected.txt" timeout 600 "$DOTNET" run
  done
}

# ---- swift: Linux の静的ライブラリをリンクして実行する。標準エラーは捨てる（WSL では swift-driver が safeExec の警告を出す） ----
stage_swift() {
  SWIFT=""
  if command -v swift > /dev/null 2>&1; then
    SWIFT=swift
  elif [ -x "${SWIFTLY_HOME_DIR:-$HOME/.local/share/swiftly}/bin/swift" ]; then
    SWIFT="${SWIFTLY_HOME_DIR:-$HOME/.local/share/swiftly}/bin/swift"
  fi
  if [ -z "$SWIFT" ]; then
    echo "e2e: Swift の確認をスキップ（swift が無い）"
    return 0
  fi
  for app in $SWIFT_APPS; do
    check "Swift $app" "$app" "$app/expected.txt" timeout 900 sh -c "\"$SWIFT\" run -q 2> /dev/null"
  done
}

# ---- kotlin: Linux の共有ライブラリ（JNI のグルー入り）を、JVM の Kotlin のアプリから読み込んで実行する ----
KOTLIN_APPS="examples/app/kotlin test/e2e/kinds_kotlin test/e2e/objs_kotlin test/e2e/inh_kotlin test/e2e/thr_kotlin test/e2e/blk_kotlin test/e2e/blkt_kotlin test/e2e/cb_kotlin test/e2e/cbt_kotlin"
stage_kotlin() {
  KOTLINC=${KOTLINC:-$(command -v kotlinc || true)}
  JAVA=java
  [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/java" ] && JAVA="$JAVA_HOME/bin/java"
  if [ -z "$KOTLINC" ] || ! command -v "$JAVA" > /dev/null 2>&1; then
    echo "e2e: Kotlin の確認をスキップ（kotlinc か java が無い）"
    return 0
  fi
  for app in $KOTLIN_APPS; do
    case "$app" in
      examples/*) b="$ROOT/examples/bindings" ;;
      *) b="$ROOT/$(dirname "$app")/$(basename "$app" _kotlin)_core/bindings" ;;
    esac
    jar="$TMP/kotlin_$(basename "$app").jar"
    if ! "$KOTLINC" -nowarn "$app/Main.kt" "$b"/kotlin/src/*/*.kt -include-runtime -d "$jar" > "$jar.log" 2>&1; then
      cat "$jar.log" >&2
      echo "e2e: Kotlin $app のコンパイルに失敗しました" >&2
      exit 1
    fi
    check "Kotlin $app" . "$app/expected.txt" timeout 600 "$JAVA" -Djava.library.path="$b/native/$RID" -jar "$jar"
  done
}

# ---- android: Kotlin を生成するコアを Android 向け（Kotlin のグルー入り）に生成し、NDK で C のアプリをリンクする ----
# 生成物は build/android/<名前>/（bindings/ と、リンクした C のアプリ c-<rid>）に置く（android-run と CI のエミュレーターのジョブが使う）。
# gen で作った spinbind の実行ファイルと、Spinel のソース（Android 用のランタイムをビルドする）を使う
ANDROID_OUT="$ROOT/build/android"
# 名前:コア:C のアプリ（無ければ -）:Kotlin のアプリ
ANDROID_CASES="example:examples/core:examples/app/c:examples/app/kotlin"
for c in kinds objs inh thr blk blkt cb cbt; do
  capp=test/e2e/${c}_c
  [ -f "$capp/main.c" ] || capp=-
  ANDROID_CASES="$ANDROID_CASES $c:test/e2e/${c}_core:$capp:test/e2e/${c}_kotlin"
done
ANDROID_ABIS="android-arm64:aarch64:arm64-v8a android-x64:x86_64:x86_64"

stage_android() {
  ndk=${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}
  if [ -z "$ndk" ]; then
    echo "e2e: Android の確認をスキップ（ANDROID_NDK_HOME も ANDROID_NDK_ROOT も無い）"
    return 0
  fi
  case "$(uname -s)" in Darwin) host=darwin-x86_64 ;; *) host=linux-x86_64 ;; esac
  bin="$ndk/toolchains/llvm/prebuilt/$host/bin"
  rm -rf "$ANDROID_OUT" && mkdir -p "$ANDROID_OUT"
  # 生成は並列に（Android 用のランタイムのビルドは spinbind が 1 つずつにする）
  pids=""
  for k in $ANDROID_CASES; do
    name=${k%%:*}; rest=${k#*:}; core=${rest%%:*}
    d="$ANDROID_OUT/$name"
    mkdir -p "$d"
    cp -R "$core" "$d/core"
    rm -rf "$d/core/build" "$d/core/bindings"
    sed -i.bak -e "s#^spinbind = { path = .*#spinbind = { path = \"$ROOT\" }#" -e 's#^out = .*#out = "../bindings"#' \
      -e 's#^targets = .*#targets = ["kotlin"]#' -e 's#^platforms = .*#platforms = ["android"]#' "$d/core/spin.toml"
    (cd "$d/core" && "$ROOT/examples/core/build/bin/spinbind") > "$d/gen.log" 2>&1 &
    pids="$pids $!:$name"
  done
  bad=""
  for p in $pids; do
    pid=${p%%:*}; name=${p#*:}
    if ! wait "$pid"; then bad="$bad $name"; cat "$ANDROID_OUT/$name/gen.log" >&2; fi
  done
  [ -z "$bad" ] || { echo "e2e: Android 向けの生成に失敗しました:$bad" >&2; exit 1; }

  for k in $ANDROID_CASES; do
    name=${k%%:*}; rest=${k#*:}; capp=$(echo "$rest" | cut -d: -f2)
    d="$ANDROID_OUT/$name"
    n="$d/bindings/native"
    lib=$(basename "$n"/*.h .h)
    pkg=$(basename "$(ls -d "$d"/bindings/kotlin/src/*)")
    for p in $ANDROID_ABIS; do
      rid=${p%%:*}; r2=${p#*:}; triple=${r2%%:*}; abi=${r2#*:}
      so="$n/$rid/lib$lib.so"
      if [ "$capp" != "-" ]; then
        "$bin/$triple-linux-android34-clang" -O1 -Wall -I"$n" "$capp/main.c" -L"$n/$rid" -l"$lib" -o "$d/c-$rid"
      fi
      # 公開するのは spb_* と JNI のグルー（Java_*）だけ
      bad=$("$bin/llvm-nm" -D --defined-only "$so" | awk '{print $3}' | grep -v -e "^spb_${lib}_" -e "^Java_${pkg}_SpbNative_" || true)
      [ -z "$bad" ] || { echo "e2e: Android $name $rid が余計なシンボルを公開しています: $bad" >&2; exit 1; }
      "$bin/llvm-nm" -D --defined-only "$so" | grep -q " Java_${pkg}_SpbNative_f0\$" || { echo "e2e: Android $name $rid に JNI のグルーがありません" >&2; exit 1; }
      # 16 KB のページサイズの端末でも読み込める（LOAD のアラインメントが 16 KB）
      "$bin/llvm-readelf" -l "$so" | awk '$1 == "LOAD" { print $NF }' | grep -qvx 0x4000 && { echo "e2e: Android $name $rid の LOAD のアラインメントが 16 KB ではありません" >&2; exit 1; }
      cmp -s "$so" "$d/bindings/kotlin/jniLibs/$abi/lib$lib.so" || { echo "e2e: Android $name の jniLibs/$abi に $rid のライブラリがありません" >&2; exit 1; }
    done
    echo "e2e: Android $name ok"
  done
}

# ---- android-run: android の生成物を、adb でつないだ端末（エミュレーター）の上で動かす ----
# C のアプリはそのまま、Kotlin のアプリは kotlinc で jar にして D8 で dex にし、app_process で実行する（APK は作らない）。
# 要るもの: adb（つないだ端末が 1 つ）、kotlinc（PATH か KOTLINC）、java、D8（環境変数 R8_JAR の r8.jar）
stage_android_run() {
  KOTLINC=${KOTLINC:-$(command -v kotlinc || true)}
  JAVA=java
  [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/java" ] && JAVA="$JAVA_HOME/bin/java"
  if ! command -v adb > /dev/null 2>&1 || [ -z "$KOTLINC" ] || [ -z "${R8_JAR:-}" ] || [ ! -d "$ANDROID_OUT" ]; then
    echo "e2e: Android の端末での確認をスキップ（adb・kotlinc・R8_JAR・build/android のいずれかが無い）"
    return 0
  fi
  abi=$(adb shell getprop ro.product.cpu.abi | tr -d '\r')
  case "$abi" in
    x86_64) rid=android-x64 ;;
    arm64-v8a) rid=android-arm64 ;;
    *) echo "e2e: 端末の ABI（$abi）に合うライブラリがありません" >&2; exit 1 ;;
  esac
  echo "e2e: 端末: Android $(adb shell getprop ro.build.version.release | tr -d '\r')（API $(adb shell getprop ro.build.version.sdk | tr -d '\r')、$abi）"
  remote=/data/local/tmp/spinbind-e2e
  adb shell rm -rf "$remote" > /dev/null
  for k in $ANDROID_CASES; do
    name=${k%%:*}; rest=${k#*:}; capp=$(echo "$rest" | cut -d: -f2); kapp=$(echo "$rest" | cut -d: -f3)
    d="$ANDROID_OUT/$name"
    n="$d/bindings/native"
    lib=$(basename "$n"/*.h .h)
    rd="$remote/$name"
    adb shell mkdir -p "$rd" > /dev/null
    adb push "$n/$rid/lib$lib.so" "$rd/" > /dev/null
    if [ "$capp" != "-" ]; then
      adb push "$d/c-$rid" "$rd/c" > /dev/null
      adb shell chmod 755 "$rd/c" > /dev/null
      check "Android C $name" . "$capp/expected.txt" timeout 300 adb shell -T "cd $rd && LD_LIBRARY_PATH=$rd ./c"
    fi
    jar="$d/kotlin.jar"
    if ! "$KOTLINC" -nowarn "$kapp/Main.kt" "$d"/bindings/kotlin/src/*/*.kt -include-runtime -d "$jar" > "$jar.log" 2>&1; then
      cat "$jar.log" >&2
      echo "e2e: Kotlin $kapp のコンパイルに失敗しました" >&2
      exit 1
    fi
    rm -rf "$d/dex" && mkdir -p "$d/dex"
    "$JAVA" -cp "$R8_JAR" com.android.tools.r8.D8 --release --min-api 34 --output "$d/dex" "$jar"
    adb push "$d/dex/classes.dex" "$rd/" > /dev/null
    check "Android Kotlin $name" . "$kapp/expected.txt" timeout 600 adb shell -T "cd $rd && CLASSPATH=$rd/classes.dex app_process -Djava.library.path=$rd $rd MainKt"
  done
}

# ---- ruby: Linux の共有ライブラリを ffi gem で読み込んで実行する ----
stage_ruby() {
  if ! command -v ruby > /dev/null 2>&1; then
    echo "e2e: Ruby の確認をスキップ（ruby が無い）"
    return 0
  fi
  if ! ruby -e 'require "ffi"' > /dev/null 2>&1; then
    # ffi gem を spinbind のキャッシュに入れて使う（手元の Ruby の環境は変えない）
    gems="${XDG_CACHE_HOME:-$HOME/.cache}/spinbind/ruby-gems/$(ruby -e 'print RUBY_ENGINE, "-", RbConfig::CONFIG["ruby_version"]')"
    GEM_HOME=$gems; GEM_PATH="$gems:$(ruby -e 'print Gem.path.join(":")')"; export GEM_HOME GEM_PATH
    if ! ruby -e 'require "ffi"' > /dev/null 2>&1; then
      echo "e2e: ffi gem を $gems に入れます"
      gem install ffi --no-document
    fi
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

run_stage() {
  case "$1" in
    gen) stage_gen ;;
    c) stage_c ;;
    rust) stage_rust ;;
    rust-win) stage_rust_win ;;
    rust-xgnu) stage_rust_xgnu ;;
    csharp) stage_csharp ;;
    swift) stage_swift ;;
    ruby) stage_ruby ;;
    kotlin) stage_kotlin ;;
    android) stage_android ;;
    android-run) stage_android_run ;;
    *) echo "e2e: 未知の段階: $1（gen / c / rust / rust-win / rust-xgnu / csharp / swift / ruby / kotlin / android / android-run）" >&2; exit 2 ;;
  esac
}

# 指定した段階だけを順に
if [ $# -gt 0 ]; then
  for s in "$@"; do run_stage "$s"; done
  exit 0
fi

# 全部: gen と c は順に、残りは並列に（出力は段階ごとのログに受けて、終わってから順に表示する）
start=$(date +%s)
stage_gen
echo "e2e: gen $(( $(date +%s) - start )) 秒"
t=$(date +%s)
stage_c
echo "e2e: c $(( $(date +%s) - t )) 秒"
prepare_windows
pids=""
for s in rust rust-win rust-xgnu csharp swift ruby kotlin android; do
  (t=$(date +%s); run_stage "$s"; echo "e2e: $s $(( $(date +%s) - t )) 秒") > "$TMP/stage_$s.log" 2>&1 &
  pids="$pids $!:$s"
done
bad=""
for p in $pids; do
  pid=${p%%:*}; s=${p#*:}
  if ! wait "$pid"; then bad="$bad $s"; fi
done
for p in $pids; do
  s=${p#*:}
  echo "---- $s"
  cat "$TMP/stage_$s.log"
done
echo "e2e: $(( $(date +%s) - start )) 秒"
if [ -n "$bad" ]; then
  echo "e2e: 失敗した段階:$bad" >&2
  exit 1
fi
echo "e2e: all ok"
