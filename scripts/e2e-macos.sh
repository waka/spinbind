#!/bin/sh
# macOS counterpart of scripts/e2e.sh: generates bindings from examples/core and test/e2e/*_core and compares
# the output of C hosts (static / dylib / dlopen) and Rust, Swift, C# and Ruby apps with expected output.
#
# Keeps going after failures and lists them at the end (exit 1), so one CI run reveals as much as possible;
# also prints library diagnostics (otool -L, exported symbols). Cores are generated in parallel, and Rust,
# Swift and C# run in parallel after C (per-stage logs printed afterwards in order). C#, Swift and Ruby
# run only when dotnet, swift and ruby exist. iOS: C and Swift apps linked against the simulator libraries
# run on the iOS simulator; device builds are only linked.
#
# Set SPINEL_PATH when spinel / spin are not on PATH.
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
# Failures go to a file so parallel stages can report them too
: > "$TMP/failed"
fail() {
  echo "e2e: failed: $1" >&2
  echo "  $1" >> "$TMP/failed"
}

case "$(uname -m)" in
  arm64) RID=osx-arm64 ;;
  x86_64) RID=osx-x64 ;;
  *) echo "e2e: unsupported CPU: $(uname -m)" >&2; exit 1 ;;
esac

# Fail if a static library exports anything besides spb_, including C tentative definitions (common symbols):
# two statically linked Spinel libraries would clash or silently share them
leak_check() {
  local a=$1 leaked
  leaked=$(nm -gU "$a" | grep -E '^[0-9a-f]+ [A-Z] ' | grep -v ' _spb_')
  if [ -n "$leaked" ]; then
    echo "$leaked" | head -20
    fail "$a exports symbols other than spb_"
  else
    echo "e2e: $(basename "$(dirname "$a")")/$(basename "$a") exports only spb_ symbols ok"
  fi
}

diag() {
  local n=$1 lib=$2
  echo "---- $lib ($n/$RID)"
  ls -l "$n/$RID" || true
  otool -L "$n/$RID/lib$lib.dylib" || true
  echo "dylib exported symbols:"; nm -gU "$n/$RID/lib$lib.dylib" | head -40 || true
  leak_check "$n/$RID/lib$lib.a"
  echo "$lib.libs: $(cat "$n/$RID/$lib.libs" 2>/dev/null | tr '\n' ' ')"
}

# Runs a command in DIR, writing stdout to OUT, and compares it with EXPECTED (NAME labels failures)
check() {
  local name=$1 dir=$2 expected=$3 out; shift 3
  out="$TMP/out_$(echo "$name" | tr -c 'A-Za-z0-9' '_').txt"
  if (cd "$dir" && "$@") > "$out.raw" 2> "$out.err"; then
    tr '\000' ' ' < "$out.raw" > "$out"
    if diff -u "$expected" "$out"; then
      echo "e2e: $name ok"
    else
      echo "---- $name stderr" >&2; tail -20 "$out.err" >&2
      fail "$name (unexpected output)"
    fi
  else
    echo "---- $name stderr" >&2; tail -40 "$out.err" >&2
    echo "---- $name stdout" >&2; tail -20 "$out.raw" >&2
    fail "$name (non-zero exit status)"
  fi
}

# Generate all cores in parallel; GENERATED lists the ones that succeeded (checks for the rest are skipped)
GENERATED=""
# The spinbind binary is the same for every core: build it once in examples/core and run it in each core directory
gen_all() {
  if ! (cd examples/core && spin build); then
    fail "building spinbind"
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
      fail "generating $c"
    fi
  done
}

generated() {
  case " $GENERATED " in *" $1 "*) return 0 ;; esac
  return 1
}

# C host: link against both the static library and the dylib and run
c_host() {
  local name=$1 src=$2 n=$3 lib=$4 expected=$5
  if cc -O1 -Wall -I"$n" "$src" "$n/$RID/lib$lib.a" $(cat "$n/$RID/$lib.libs") -lpthread -o "$TMP/${name}_a"; then
    check "C $name (a)" . "$expected" timeout 120 "$TMP/${name}_a"
  else
    fail "linking C $name (a)"
  fi
  if cc -O1 -Wall -I"$n" "$src" -L"$n/$RID" -l"$lib" -Wl,-rpath,"$n/$RID" -lpthread -o "$TMP/${name}_dylib"; then
    check "C $name (dylib)" . "$expected" timeout 120 "$TMP/${name}_dylib"
  else
    fail "linking C $name (dylib)"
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

# dlopen the threaded core at runtime as C# does (survives dlclose; works from a forked child)
TN="$ROOT/test/e2e/thr_core/bindings/native"
if [ -f "$TN/$RID/libthr.dylib" ]; then
  if cc -O1 -Wall -I"$TN" test/e2e/thr_c/dlopen.c -o "$TMP/thr_dl"; then
    check "C threads (dlopen)" . test/e2e/thr_c/expected_dlopen.txt timeout 120 "$TMP/thr_dl" "$TN/$RID/libthr.dylib"
  else
    fail "building C threads (dlopen)"
  fi
fi

# Rust (static library)
stage_rust() {
if command -v cargo > /dev/null 2>&1; then
  for app in examples/app/rust test/e2e/kinds_rust test/e2e/objs_rust test/e2e/inh_rust test/e2e/thr_rust \
             test/e2e/blk_rust test/e2e/blkt_rust test/e2e/cb_rust test/e2e/cbt_rust; do
    check "Rust $app" "$app" "$app/expected.txt" timeout 600 cargo run -q
  done
else
  echo "e2e: skipping the Rust check (no cargo)"
fi
}

stage_swift() {

# Swift (static library)
if command -v swift > /dev/null 2>&1; then
  for app in $SWIFT_APPS; do
    check "Swift $app" "$app" "$app/expected.txt" timeout 900 swift run -q
  done
else
  echo "e2e: skipping the Swift check (no swift)"
fi

# Swift .xcframework (binaryTarget): spinbind builds it on macOS and Package.swift uses it there
XCF="examples/bindings/swift/HogeCore/CHogeCore.xcframework"
if [ -d "$XCF" ]; then
  echo "---- $XCF"; find "$XCF" -maxdepth 3 | sort
  cat "$XCF/Info.plist" || true
  echo "e2e: xcframework ok"
else
  fail "xcframework ($XCF was not created)"
fi

if command -v swift > /dev/null 2>&1 && [ -d "$XCF" ]; then
  # Depend on it by git URL: URL dependencies cannot use unsafeFlags, which proves macOS does not use them.
  # Only the package becomes a git repository, without bindings/native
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
    check "Swift (git URL dependency)" "$URLAPP" examples/app/swift/expected.txt timeout 900 swift run -q
  else
    fail "preparing the repository for Swift (git URL dependency)"
  fi
fi

if command -v xcodebuild > /dev/null 2>&1 && [ -d "$XCF" ]; then
  # Build with Xcode's build system (the path an Xcode project takes)
  DD="$TMP/dd"
  if (cd examples/app/swift && xcodebuild build -scheme HogeApp -destination 'platform=macOS' -derivedDataPath "$DD" -quiet > "$TMP/xcodebuild.log" 2>&1); then
    check "Swift (xcodebuild)" . examples/app/swift/expected.txt timeout 120 "$DD/Build/Products/Debug/HogeApp"
  else
    echo "---- xcodebuild log" >&2; tail -60 "$TMP/xcodebuild.log" >&2
    fail "building Swift (xcodebuild)"
  fi
else
  echo "e2e: skipping the xcodebuild check (no xcodebuild or xcframework)"
fi

}

# iOS: run C and Swift apps built for the simulator (iossimulator-arm64) with `xcrun simctl spawn`.
# Device builds (ios-arm64) are only linked (CI cannot run them)
IOS_MIN=13.0
IOS_SIM_TARGET=arm64-apple-ios$IOS_MIN-simulator
stage_ios() {
if ! command -v xcrun > /dev/null 2>&1 || ! xcrun --sdk iphonesimulator --show-sdk-path > /dev/null 2>&1; then
  echo "e2e: skipping the iOS check (no Xcode iOS Simulator SDK)"
  return
fi
if [ "$(uname -m)" != arm64 ]; then
  echo "e2e: skipping the iOS check (Simulator libraries are built only for Apple silicon Macs)"
  return
fi
SIM_SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)

# Boot the first available iPhone simulator
xcrun simctl list devices available
UDID=$(xcrun simctl list devices available | grep -E '^ +iPhone' | head -1 | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}')
if [ -z "$UDID" ]; then
  fail "iOS (no usable iPhone simulator)"
  return
fi
echo "e2e: booting simulator $UDID"
xcrun simctl boot "$UDID" 2> /dev/null || true
if ! timeout 300 xcrun simctl bootstatus "$UDID" > /dev/null; then
  fail "iOS (simulator $UDID does not boot)"
  return
fi

# Library diagnostics (CPU and platform; LC_BUILD_VERSION platform 2 = iOS, 7 = iOS simulator)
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

# C: link and run for the simulator; link only for devices
ios_c() {
  local name=$1 src=$2 n=$3 lib=$4 expected=$5
  if xcrun --sdk iphonesimulator clang -target "$IOS_SIM_TARGET" -O1 -Wall -I"$n" "$src" "$n/iossimulator-arm64/lib$lib.a" \
       $(cat "$n/iossimulator-arm64/$lib.libs") -lpthread -o "$TMP/ios_${name}"; then
    check "iOS C $name (simulator)" . "$expected" timeout 300 xcrun simctl spawn "$UDID" "$TMP/ios_${name}"
  else
    fail "linking iOS C $name (simulator)"
  fi
  if xcrun --sdk iphoneos clang -target "arm64-apple-ios$IOS_MIN" -O1 -Wall -I"$n" "$src" "$n/ios-arm64/lib$lib.a" \
       $(cat "$n/ios-arm64/$lib.libs") -lpthread -o "$TMP/iosdev_${name}"; then
    echo "e2e: iOS C $name (device link) ok"
  else
    fail "iOS C $name (device link)"
  fi
}
generated examples/core && ios_c example examples/app/c/main.c "$N" hoge_core examples/app/c/expected.txt
for c in kinds objs inh blk blkt cb cbt thr conc; do
  generated test/e2e/${c}_core || continue
  [ -f test/e2e/${c}_c/main.c ] && ios_c "$c" test/e2e/${c}_c/main.c "$ROOT/test/e2e/${c}_core/bindings/native" "$c" test/e2e/${c}_c/expected.txt
done

# Swift: build with the xcframework's simulator slice and run on the simulator
if command -v swift > /dev/null 2>&1; then
  for app in $SWIFT_APPS; do
    sp="$TMP/iosbuild_$(echo "$app" | tr '/' '_')"
    if (cd "$app" && timeout 900 swift build -q --triple "$IOS_SIM_TARGET" --sdk "$SIM_SDK" --scratch-path "$sp") > "$sp.log" 2>&1; then
      bin=$(cd "$app" && swift build --show-bin-path --triple "$IOS_SIM_TARGET" --sdk "$SIM_SDK" --scratch-path "$sp" 2> /dev/null)
      exe=$(find "$bin" -maxdepth 1 -type f -perm -u+x -name '*App' 2> /dev/null | head -1)
      if [ -n "$exe" ]; then
        check "iOS Swift $app (simulator)" . "$app/expected.txt" timeout 300 xcrun simctl spawn "$UDID" "$exe"
      else
        echo "bin: $bin" >&2; ls "$sp" "$bin" 2>&1 | head -40 >&2
        fail "iOS Swift $app (executable not found)"
      fi
    else
      echo "---- iOS Swift $app build log" >&2; tail -60 "$sp.log" >&2
      fail "building iOS Swift $app (simulator)"
    fi
  done
else
  echo "e2e: skipping the iOS Swift check (no swift)"
fi

# Xcode's build system must build for iOS devices and the simulator (the path an Xcode project takes).
# Target the booted simulator so only this Mac's arm64 is built, as when running from Xcode:
# generic/platform=iOS Simulator also builds x86_64, which fails to link since the simulator libraries are arm64 only
if command -v xcodebuild > /dev/null 2>&1; then
  for dest in "platform=iOS Simulator,id=$UDID" "generic/platform=iOS"; do
    if (cd examples/app/swift && xcodebuild build -scheme HogeApp -destination "$dest" -derivedDataPath "$TMP/dd_ios" -quiet \
          CODE_SIGNING_ALLOWED=NO > "$TMP/xcodebuild_ios.log" 2>&1); then
      echo "e2e: iOS Swift (xcodebuild, $dest) ok"
    else
      echo "---- xcodebuild ($dest) log" >&2; tail -60 "$TMP/xcodebuild_ios.log" >&2
      fail "building iOS Swift (xcodebuild, $dest)"
    fi
  done
fi

xcrun simctl shutdown "$UDID" > /dev/null 2>&1 || true
}

# C# (dylib copied to the output directory and loaded via DllImport)
stage_csharp() {
if command -v dotnet > /dev/null 2>&1 && dotnet --list-sdks 2>/dev/null | grep -q '^10\.'; then
  for app in $CSHARP_APPS; do
    check "C# $app" "$app" "$app/expected.txt" timeout 600 dotnet run
  done
else
  echo "e2e: skipping the C# check (no .NET 10 SDK)"
fi
}

# Ruby (dylib loaded with the ffi gem, installed into ~/.cache/spinbind/ruby-gems if missing)
stage_ruby() {
if ! command -v ruby > /dev/null 2>&1; then
  echo "e2e: skipping the Ruby check (no ruby)"
  return
fi
if ! ruby -e 'require "ffi"' > /dev/null 2>&1; then
  gems="${XDG_CACHE_HOME:-$HOME/.cache}/spinbind/ruby-gems/$(ruby -e 'print RUBY_ENGINE, "-", RbConfig::CONFIG["ruby_version"]')"
  GEM_HOME=$gems; GEM_PATH="$gems:$(ruby -e 'print Gem.path.join(":")')"; export GEM_HOME GEM_PATH
  ruby -e 'require "ffi"' > /dev/null 2>&1 || gem install ffi --no-document || fail "installing the ffi gem"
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
  wait "$pid" || fail "stage $s exited abnormally"
  echo "---- $s"
  cat "$TMP/stage_$s.log"
done
echo "e2e: total $(( $(date +%s) - start )) s"

if [ -s "$TMP/failed" ]; then
  echo "e2e: failed checks:" >&2
  cat "$TMP/failed" >&2
  exit 1
fi
echo "e2e: all ok"
