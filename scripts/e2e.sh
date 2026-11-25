#!/bin/sh
# End-to-end tests (Linux). Generates bindings from examples/core and test/e2e/*_core and compares the
# output of C hosts (shared / static / dlopen) and Rust, C#, Swift, Ruby and Kotlin apps with expected output.
# Optional stages run only when their tools exist:
#   - Windows DLLs via C hosts, when WSL interop can start .exe files
#   - C# with a .NET 10 SDK (in WSL, or Windows' dotnet.exe via interop)
#   - Rust on Windows (msvc) with Windows' cargo; cross-built from Linux with rustup's x86_64-pc-windows-gnu
#   - Swift with swift (also found under ~/.local/share/swiftly)
#   - Ruby with ruby (the ffi gem goes to ~/.cache/spinbind/ruby-gems if missing)
#   - Kotlin on the JVM with kotlinc and java (generation needs the JDK's jni.h, via JAVA_HOME or javac on PATH)
#   - Android with an NDK (ANDROID_NDK_HOME or ANDROID_NDK_ROOT): generate and link (android); run the C and
#     Kotlin apps on an adb-connected device (android-run, excluded from a full run)
#
#   scripts/e2e.sh              everything (gen, then c, then the rest in parallel)
#   scripts/e2e.sh STAGE...     only the given stages, in order (CI runs one per job)
#
# Stages: gen, c, rust, rust-win, rust-xgnu, csharp, swift, ruby, kotlin, android, android-run.
# All but gen and android use already generated bindings (android needs Spinel's source and the spinbind binary).
#
# Set SPINEL_PATH when spinel / spin are not on PATH.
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

CORES="examples/core test/e2e/kinds_core test/e2e/objs_core test/e2e/inh_core test/e2e/thr_core test/e2e/blk_core test/e2e/blkt_core test/e2e/cb_core test/e2e/cbt_core test/e2e/conc_core"
RID="linux-$(uname -m | sed 's/x86_64/x64/; s/aarch64/arm64/')"
MINGW=$(command -v x86_64-w64-mingw32-gcc-posix || true)
WSL=""
[ -e /proc/sys/fs/binfmt_misc/WSLInterop ] && WSL=1

# Runs a command in DIR, writing stdout to OUT (CRs stripped, NULs turned into spaces).
# Captured to a file rather than piped so the exit status is kept and late hangs or crashes are caught
run_in() {
  local dir=$1 out=$2; shift 2
  if ! (cd "$dir" && "$@") > "$out.raw"; then
    echo "e2e: failed (in $dir: $*)" >&2
    exit 1
  fi
  tr -d '\r' < "$out.raw" | tr '\000' ' ' > "$out"
}

# Compares output run in DIR with EXPECTED. NAME also names temp files, so keep it unique across parallel stages
check() {
  local name=$1 dir=$2 expected=$3 out; shift 3
  out="$TMP/out_$(echo "$name" | tr -c 'A-Za-z0-9' '_').txt"
  run_in "$dir" "$out" "$@"
  diff -u "$expected" "$out"
  echo "e2e: $name ok"
}

# ---- gen: generate all cores in parallel (spinbind serializes Windows runtime builds with flock) ----
# The spinbind binary is the same for every core, so build it once in examples/core and run it in each core
# directory (spin run spinbind rebuilds it per core, ~1 min each; generation itself takes seconds)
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
    echo "e2e: generation failed:$bad" >&2
    exit 1
  fi
  echo "e2e: gen ok"
}

# Links the C host against both the static and shared library and runs it
c_both() {
  local name=$1 src=$2 n=$3 lib=$4 expected=$5
  cc -O1 -Wall -I"$n" "$src" "$n/$RID/lib$lib.a" $(cat "$n/$RID/$lib.libs") -lpthread -o "$TMP/${name}_a"
  cc -O1 -Wall -I"$n" "$src" -L"$n/$RID" -l"$lib" -Wl,-rpath,"$n/$RID" -lpthread -o "$TMP/${name}_so"
  check "C $name (a)" . "$expected" timeout 120 "$TMP/${name}_a"
  check "C $name (so)" . "$expected" timeout 120 "$TMP/${name}_so"
}

# Windows DLL through the C host (only when WSL interop can start .exe files)
c_win() {
  local name=$1 src=$2 n=$3 lib=$4 expected=$5 d
  d="$TMP/win_$name"
  mkdir -p "$d"
  "$MINGW" -O1 -I"$n" "$src" "$n/win-x64/lib$lib.dll.a" -static -o "$d/$name.exe"
  cp "$n/win-x64/$lib.dll" "$d/"
  check "C $name (Windows DLL)" "$d" "$expected" timeout 120 "./$name.exe"
}

# ---- c: C hosts for examples and the object / inheritance / block / Proc / thread cores ----
stage_c() {
  N="$ROOT/examples/bindings/native"
  c_both example examples/app/c/main.c "$N" hoge_core examples/app/c/expected.txt
  for c in objs inh blk blkt cb cbt thr conc; do
    c_both "$c" test/e2e/${c}_c/main.c "$ROOT/test/e2e/${c}_core/bindings/native" "$c" test/e2e/${c}_c/expected.txt
  done
  # dlopen the threaded core at runtime as C# does: checks it avoids static TLS, survives dlclose,
  # and works when called from a forked child
  TN="$ROOT/test/e2e/thr_core/bindings/native"
  cc -O1 -Wall -I"$TN" test/e2e/thr_c/dlopen.c -ldl -o "$TMP/thr_dl"
  check "C threads (dlopen)" . test/e2e/thr_c/expected_dlopen.txt timeout 120 "$TMP/thr_dl" "$TN/$RID/libthr.so"
  if [ -n "$MINGW" ] && [ -n "$WSL" ] && [ -f "$N/win-x64/hoge_core.dll" ]; then
    c_win example examples/app/c/main.c "$N" hoge_core examples/app/c/expected.txt
    c_win thr test/e2e/thr_c/main.c "$TN" thr test/e2e/thr_c/expected.txt
    c_win conc test/e2e/conc_c/main.c "$ROOT/test/e2e/conc_core/bindings/native" conc test/e2e/conc_c/expected.txt
    # LoadLibrary at runtime as C# does; must stay loaded after FreeLibrary
    "$MINGW" -O1 -Wall -I"$TN" test/e2e/thr_c/loadlib.c -static -o "$TMP/win_thr/loadlib.exe"
    check "C threads (Windows LoadLibrary)" "$TMP/win_thr" test/e2e/thr_c/expected_loadlib.txt timeout 120 ./loadlib.exe
  else
    echo "e2e: skipping the Windows DLL check (missing the DLL, mingw-w64 or WSL interop)"
  fi
}

# ---- rust: Linux Rust apps (static library) ----
stage_rust() {
  for app in $RUST_APPS; do
    check "Rust $app" "$app" "$app/expected.txt" timeout 600 cargo run -q
  done
}

# Windows-side apps (C# / Rust) run from a copy in a Windows temp directory: Windows tools are slow and
# flaky on the WSL filesystem. Prepared once, before the parallel stages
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

# ---- rust-win: Windows cargo.exe (default msvc target), using the DLL via raw-dylib ----
stage_rust_win() {
  prepare_windows
  WCARGO=""
  if [ -n "$WINROOT" ]; then
    p=$(cmd.exe /c 'where cargo.exe' 2>/dev/null | tr -d '\r' | head -1)
    [ -n "$p" ] && WCARGO=$(wslpath "$p")
  fi
  if [ -z "$WCARGO" ]; then
    echo "e2e: skipping the Rust (Windows) check (missing the DLL, WSL interop or cargo on the Windows side)"
    return 0
  fi
  for app in $WIN_RUST_APPS; do
    check "Rust (Windows) $app" "$WINROOT/$app" "$app/expected.txt" "$WCARGO" run -q
  done
}

# ---- rust-xgnu: cross-build from Linux for Windows (gnu target) and run via WSL interop ----
stage_rust_xgnu() {
  if [ -z "$WSL" ] || ! [ -f "$ROOT/examples/bindings/native/win-x64/hoge_core.dll" ] || ! command -v rustup > /dev/null 2>&1 ||
     ! rustup target list --installed 2>/dev/null | grep -qx x86_64-pc-windows-gnu; then
    echo "e2e: skipping the Rust (Linux to Windows) check (missing the DLL, WSL interop or the rustup x86_64-pc-windows-gnu target)"
    return 0
  fi
  for app in $WIN_RUST_APPS; do
    (cd "$app" && cargo build -q --target x86_64-pc-windows-gnu)
    d="$app/target/x86_64-pc-windows-gnu/debug"
    exe=$(sed -n 's/^name = "\(.*\)"$/\1/p' "$app/Cargo.toml" | head -1).exe
    check "Rust (Linux -> Windows gnu) $app" "$d" "$app/expected.txt" timeout 120 "./$exe"
  done
}

# ---- csharp: WSL's dotnet if present, otherwise Windows' dotnet.exe via WSL interop ----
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
    echo "e2e: skipping the C# check (no .NET 10 SDK)"
    return 0
  fi
  for app in $CSHARP_APPS; do
    check "C# $app" "$CSROOT/$app" "$app/expected.txt" timeout 600 "$DOTNET" run
  done
}

# ---- swift: link the Linux static library; stderr dropped (swift-driver warns about safeExec on WSL) ----
stage_swift() {
  SWIFT=""
  if command -v swift > /dev/null 2>&1; then
    SWIFT=swift
  elif [ -x "${SWIFTLY_HOME_DIR:-$HOME/.local/share/swiftly}/bin/swift" ]; then
    SWIFT="${SWIFTLY_HOME_DIR:-$HOME/.local/share/swiftly}/bin/swift"
  fi
  if [ -z "$SWIFT" ]; then
    echo "e2e: skipping the Swift check (no swift)"
    return 0
  fi
  for app in $SWIFT_APPS; do
    check "Swift $app" "$app" "$app/expected.txt" timeout 900 sh -c "\"$SWIFT\" run -q 2> /dev/null"
  done
}

# ---- kotlin: load the Linux shared library (with JNI glue) from Kotlin apps on the JVM ----
KOTLIN_APPS="examples/app/kotlin test/e2e/kinds_kotlin test/e2e/objs_kotlin test/e2e/inh_kotlin test/e2e/thr_kotlin test/e2e/blk_kotlin test/e2e/blkt_kotlin test/e2e/cb_kotlin test/e2e/cbt_kotlin"
stage_kotlin() {
  KOTLINC=${KOTLINC:-$(command -v kotlinc || true)}
  JAVA=java
  [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/java" ] && JAVA="$JAVA_HOME/bin/java"
  if [ -z "$KOTLINC" ] || ! command -v "$JAVA" > /dev/null 2>&1; then
    echo "e2e: skipping the Kotlin check (no kotlinc or java)"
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
      echo "e2e: Kotlin $app failed to compile" >&2
      exit 1
    fi
    check "Kotlin $app" . "$app/expected.txt" timeout 600 "$JAVA" -Djava.library.path="$b/native/$RID" -jar "$jar"
  done
}

# ---- android: generate Kotlin-enabled cores for Android and link the C apps with the NDK ----
# Output goes to build/android/<name>/ (bindings/ and the linked C app c-<rid>) for android-run and the CI
# emulator job. Uses the spinbind binary from gen and Spinel's source (to build the Android runtime)
ANDROID_OUT="$ROOT/build/android"
# name:core:C app (or -):Kotlin app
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
    echo "e2e: skipping the Android check (neither ANDROID_NDK_HOME nor ANDROID_NDK_ROOT is set)"
    return 0
  fi
  case "$(uname -s)" in Darwin) host=darwin-x86_64 ;; *) host=linux-x86_64 ;; esac
  bin="$ndk/toolchains/llvm/prebuilt/$host/bin"
  rm -rf "$ANDROID_OUT" && mkdir -p "$ANDROID_OUT"
  # Generate in parallel (spinbind serializes the Android runtime build)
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
  [ -z "$bad" ] || { echo "e2e: generation for Android failed:$bad" >&2; exit 1; }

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
      # Only spb_* and the JNI glue (Java_*) may be exported
      bad=$("$bin/llvm-nm" -D --defined-only "$so" | awk '{print $3}' | grep -v -e "^spb_${lib}_" -e "^Java_${pkg}_SpbNative_" || true)
      [ -z "$bad" ] || { echo "e2e: Android $name $rid exports extra symbols: $bad" >&2; exit 1; }
      "$bin/llvm-nm" -D --defined-only "$so" | grep -q " Java_${pkg}_SpbNative_f0\$" || { echo "e2e: Android $name $rid lacks the JNI glue" >&2; exit 1; }
      # LOAD segments must be 16 KB aligned to load on 16 KB page devices
      "$bin/llvm-readelf" -l "$so" | awk '$1 == "LOAD" { print $NF }' | grep -qvx 0x4000 && { echo "e2e: Android $name $rid has LOAD segments not aligned to 16 KB" >&2; exit 1; }
      cmp -s "$so" "$d/bindings/kotlin/jniLibs/$abi/lib$lib.so" || { echo "e2e: Android $name jniLibs/$abi lacks the $rid library" >&2; exit 1; }
    done
    echo "e2e: Android $name ok"
  done
}

# ---- android-run: run the android outputs on an adb-connected device (emulator) ----
# C apps run as is; Kotlin apps are compiled to a jar with kotlinc, dexed with D8 and started with
# app_process (no APK). Needs adb (one device), kotlinc (PATH or KOTLINC), java, and D8 (r8.jar in R8_JAR)
stage_android_run() {
  KOTLINC=${KOTLINC:-$(command -v kotlinc || true)}
  JAVA=java
  [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/java" ] && JAVA="$JAVA_HOME/bin/java"
  if ! command -v adb > /dev/null 2>&1 || [ -z "$KOTLINC" ] || [ -z "${R8_JAR:-}" ] || [ ! -d "$ANDROID_OUT" ]; then
    echo "e2e: skipping the Android device check (missing adb, kotlinc, R8_JAR or build/android)"
    return 0
  fi
  abi=$(adb shell getprop ro.product.cpu.abi | tr -d '\r')
  case "$abi" in
    x86_64) rid=android-x64 ;;
    arm64-v8a) rid=android-arm64 ;;
    *) echo "e2e: no library matches the device ABI ($abi)" >&2; exit 1 ;;
  esac
  echo "e2e: device: Android $(adb shell getprop ro.build.version.release | tr -d '\r') (API $(adb shell getprop ro.build.version.sdk | tr -d '\r'), $abi)"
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
      echo "e2e: Kotlin $kapp failed to compile" >&2
      exit 1
    fi
    rm -rf "$d/dex" && mkdir -p "$d/dex"
    "$JAVA" -cp "$R8_JAR" com.android.tools.r8.D8 --release --min-api 34 --output "$d/dex" "$jar"
    adb push "$d/dex/classes.dex" "$rd/" > /dev/null
    check "Android Kotlin $name" . "$kapp/expected.txt" timeout 600 adb shell -T "cd $rd && CLASSPATH=$rd/classes.dex app_process -Djava.library.path=$rd $rd MainKt"
  done
}

# ---- ruby: load the Linux shared library with the ffi gem ----
stage_ruby() {
  if ! command -v ruby > /dev/null 2>&1; then
    echo "e2e: skipping the Ruby check (no ruby)"
    return 0
  fi
  if ! ruby -e 'require "ffi"' > /dev/null 2>&1; then
    # Install the ffi gem into spinbind's cache, leaving the user's Ruby environment untouched
    gems="${XDG_CACHE_HOME:-$HOME/.cache}/spinbind/ruby-gems/$(ruby -e 'print RUBY_ENGINE, "-", RbConfig::CONFIG["ruby_version"]')"
    GEM_HOME=$gems; GEM_PATH="$gems:$(ruby -e 'print Gem.path.join(":")')"; export GEM_HOME GEM_PATH
    if ! ruby -e 'require "ffi"' > /dev/null 2>&1; then
      echo "e2e: installing the ffi gem into $gems"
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
    *) echo "e2e: unknown stage: $1 (gen / c / rust / rust-win / rust-xgnu / csharp / swift / ruby / kotlin / android / android-run)" >&2; exit 2 ;;
  esac
}

if [ $# -gt 0 ]; then
  for s in "$@"; do run_stage "$s"; done
  exit 0
fi

# Full run: gen and c in order, the rest in parallel (per-stage logs printed afterwards in order)
start=$(date +%s)
stage_gen
echo "e2e: gen $(( $(date +%s) - start )) s"
t=$(date +%s)
stage_c
echo "e2e: c $(( $(date +%s) - t )) s"
prepare_windows
pids=""
for s in rust rust-win rust-xgnu csharp swift ruby kotlin android; do
  (t=$(date +%s); run_stage "$s"; echo "e2e: $s $(( $(date +%s) - t )) s") > "$TMP/stage_$s.log" 2>&1 &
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
echo "e2e: total $(( $(date +%s) - start )) s"
if [ -n "$bad" ]; then
  echo "e2e: failed stages:$bad" >&2
  exit 1
fi
echo "e2e: all ok"
