#!/bin/sh
# examples/core からバインディングを生成し、C のホスト（共有 / 静的ライブラリ）と
# Rust のアプリで確認する。test/e2e/kinds_core では全種類の型を Rust から往復させる。
# WSL で Windows の実行ファイルを起動できる場合は、Windows 用 DLL も C のホストで確認する。
# C# は .NET 10 SDK（WSL、または WSL 相互運用で Windows 側）があれば examples/app/csharp などを実行する。
# Windows 側に cargo があれば、Rust のアプリも Windows（msvc ターゲット）で実行する。
# rustup に x86_64-pc-windows-gnu ターゲットがあれば、Linux から Windows 向けにクロスビルドして実行する。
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

# DIR でコマンドを実行し、標準出力を OUT に書く（Windows の CR を除き、NUL を空白にする）。
# パイプにすると左側の終了コードが捨てられ、出力を出し終えた後のハングや異常終了を見逃すので、
# 一度ファイルに受けてから終了コードを確かめる
run_in() {
  dir=$1; out=$2; shift 2
  if ! (cd "$dir" && "$@") > "$out.raw"; then
    echo "e2e: 失敗しました（$dir で $*）" >&2
    exit 1
  fi
  tr -d '\r' < "$out.raw" | tr '\000' ' ' > "$out"
}

(cd examples/core && spin run spinbind)

N="$ROOT/examples/bindings/native"
L="$N/linux-$(uname -m | sed 's/x86_64/x64/; s/aarch64/arm64/')"
C="$ROOT/examples/app/c"
cc -O1 -Wall -I"$N" "$C/main.c" -L"$L" -lhoge_core -Wl,-rpath,"$L" -lpthread -o "$TMP/host_so"
cc -O1 -Wall -I"$N" "$C/main.c" "$L/libhoge_core.a" $(cat "$L/hoge_core.libs") -lpthread -o "$TMP/host_a"
for v in so a; do
  run_in . "$TMP/out_$v.txt" "$TMP/host_$v"
  diff -u "$C/expected.txt" "$TMP/out_$v.txt"
  echo "e2e: C host ($v) ok"
done

# Windows: WSL の相互運用で .exe を起動できるときだけ
W="$N/win-x64"
MINGW=$(command -v x86_64-w64-mingw32-gcc-posix || true)
if [ -f "$W/hoge_core.dll" ] && [ -n "$MINGW" ] && [ -e /proc/sys/fs/binfmt_misc/WSLInterop ]; then
  # Windows 側から見える場所に置いて実行する
  "$MINGW" -O1 -I"$N" "$C/main.c" "$W/libhoge_core.dll.a" -static -o "$TMP/host.exe"
  cp "$W/hoge_core.dll" "$TMP/"
  run_in "$TMP" "$TMP/out_win.txt" ./host.exe
  diff -u "$C/expected.txt" "$TMP/out_win.txt"
  echo "e2e: C host (Windows DLL) ok"
else
  echo "e2e: Windows DLL の確認をスキップ（DLL・mingw-w64・WSL 相互運用のいずれかが無い）"
fi

# Rust: examples/app/rust と、全種類の型を通す test/e2e/kinds_rust
run_in examples/app/rust "$TMP/out_rust.txt" cargo run -q
diff -u examples/app/rust/expected.txt "$TMP/out_rust.txt"
echo "e2e: Rust app ok"

(cd test/e2e/kinds_core && spin run spinbind)
run_in test/e2e/kinds_rust "$TMP/out_kinds.txt" cargo run -q
diff -u test/e2e/kinds_rust/expected.txt "$TMP/out_kinds.txt"
echo "e2e: Rust kinds ok"

# オブジェクトの受け渡し: test/e2e/objs_core を C（静的ライブラリ）と Rust で確認する
(cd test/e2e/objs_core && spin run spinbind)
ON="$ROOT/test/e2e/objs_core/bindings/native"
OL="$ON/$(basename "$L")"
cc -O1 -Wall -I"$ON" test/e2e/objs_c/main.c "$OL/libobjs.a" $(cat "$OL/objs.libs") -lpthread -o "$TMP/objs_host"
"$TMP/objs_host" > "$TMP/out_objs_c.txt"
diff -u test/e2e/objs_c/expected.txt "$TMP/out_objs_c.txt"
echo "e2e: C objs ok"
run_in test/e2e/objs_rust "$TMP/out_objs_rust.txt" cargo run -q
diff -u test/e2e/objs_rust/expected.txt "$TMP/out_objs_rust.txt"
echo "e2e: Rust objs ok"

# 継承とポリモーフィズム: test/e2e/inh_core を C（静的ライブラリ）で確認する
(cd test/e2e/inh_core && spin run spinbind)
IN="$ROOT/test/e2e/inh_core/bindings/native"
IL="$IN/$(basename "$L")"
cc -O1 -Wall -I"$IN" test/e2e/inh_c/main.c "$IL/libinh.a" $(cat "$IL/inh.libs") -lpthread -o "$TMP/inh_host"
run_in . "$TMP/out_inh_c.txt" "$TMP/inh_host"
diff -u test/e2e/inh_c/expected.txt "$TMP/out_inh_c.txt"
echo "e2e: C inheritance ok"
run_in test/e2e/inh_rust "$TMP/out_inh_rust.txt" cargo run -q
diff -u test/e2e/inh_rust/expected.txt "$TMP/out_inh_rust.txt"
echo "e2e: Rust inheritance ok"

# ブロック（呼び出しの中で使い切るもの）: test/e2e/blk_core を C と Rust で確認する。値の受け渡し、ブロックの戻り値、
# ブロックが返した例外、ブロックの中からの再入（入れ子も）。blkt_core はスレッドを使うコアで同じことを確かめる
for c in blk blkt; do
  (cd test/e2e/${c}_core && spin run spinbind)
  BN="$ROOT/test/e2e/${c}_core/bindings/native"
  BL="$BN/$(basename "$L")"
  cc -O1 -Wall -I"$BN" test/e2e/${c}_c/main.c "$BL/lib$c.a" $(cat "$BL/$c.libs") -lpthread -o "$TMP/${c}_host"
  run_in . "$TMP/out_${c}_c.txt" timeout 120 "$TMP/${c}_host"
  diff -u test/e2e/${c}_c/expected.txt "$TMP/out_${c}_c.txt"
  echo "e2e: C blocks ($c) ok"
  # Rust のクロージャ（C# のデリゲートは下の C# でまとめて確認する）
  run_in test/e2e/${c}_rust "$TMP/out_${c}_rust.txt" timeout 300 cargo run -q
  diff -u test/e2e/${c}_rust/expected.txt "$TMP/out_${c}_rust.txt"
  echo "e2e: Rust blocks ($c) ok"
done

# 保存して後で呼ぶ Proc: test/e2e/cb_core を C（静的 / 共有ライブラリ）と Rust で確認する。保存した Proc を後の呼び出しから呼ぶ、
# 戻り値・文字列・オブジェクト、Proc が返した例外、Proc の中からの再入、コアが手放したときの解放、終了時には解放しないこと。
# cbt_core はスレッドを使うコアで、ホストの呼び出しの中とコアの Thread からの呼び出しを確かめる
for c in cb cbt; do
  (cd test/e2e/${c}_core && spin run spinbind)
  CN="$ROOT/test/e2e/${c}_core/bindings/native"
  CL="$CN/$(basename "$L")"
  cc -O1 -Wall -I"$CN" test/e2e/${c}_c/main.c "$CL/lib$c.a" $(cat "$CL/$c.libs") -lpthread -o "$TMP/${c}_a"
  cc -O1 -Wall -I"$CN" test/e2e/${c}_c/main.c -L"$CL" -l$c -Wl,-rpath,"$CL" -lpthread -o "$TMP/${c}_so"
  for v in a so; do
    run_in . "$TMP/out_${c}_$v.txt" timeout 120 "$TMP/${c}_$v"
    diff -u test/e2e/${c}_c/expected.txt "$TMP/out_${c}_$v.txt"
    echo "e2e: C stored procs ($c, $v) ok"
  done
  run_in test/e2e/${c}_rust "$TMP/out_${c}_rust.txt" timeout 300 cargo run -q
  diff -u test/e2e/${c}_rust/expected.txt "$TMP/out_${c}_rust.txt"
  echo "e2e: Rust stored procs ($c) ok"
done

# スレッドを使うコア: test/e2e/thr_core を C（静的 / 共有ライブラリ / dlopen / Windows DLL / LoadLibrary）と Rust で確認する（C# は下）。
# 複数のホストスレッドからの呼び出し、裏の Thread が GC を起こしている間の呼び出し、
# 呼び出しから戻った後も動き続ける Thread（init で起こしたものを含む）
(cd test/e2e/thr_core && spin run spinbind)
TN="$ROOT/test/e2e/thr_core/bindings/native"
TL="$TN/$(basename "$L")"
cc -O1 -Wall -I"$TN" test/e2e/thr_c/main.c "$TL/libthr.a" $(cat "$TL/thr.libs") -lpthread -o "$TMP/thr_a"
cc -O1 -Wall -I"$TN" test/e2e/thr_c/main.c -L"$TL" -lthr -Wl,-rpath,"$TL" -lpthread -o "$TMP/thr_so"
for v in a so; do
  timeout 120 "$TMP/thr_$v" > "$TMP/out_thr_$v.txt"
  diff -u test/e2e/thr_c/expected.txt "$TMP/out_thr_$v.txt"
  echo "e2e: C threads ($v) ok"
done
# C# と同じく実行時に dlopen で読み込む（static TLS に頼らないビルドになっていること）
cc -O1 -Wall -I"$TN" test/e2e/thr_c/dlopen.c -ldl -o "$TMP/thr_dl"
timeout 120 "$TMP/thr_dl" "$TL/libthr.so" > "$TMP/out_thr_dl.txt"
diff -u test/e2e/thr_c/expected_dlopen.txt "$TMP/out_thr_dl.txt"
echo "e2e: C threads (dlopen) ok"
run_in test/e2e/thr_rust "$TMP/out_thr_rust.txt" timeout 300 cargo run -q
diff -u test/e2e/thr_rust/expected.txt "$TMP/out_thr_rust.txt"
echo "e2e: Rust threads ok"
TW="$TN/win-x64"
if [ -f "$TW/thr.dll" ] && [ -n "$MINGW" ] && [ -e /proc/sys/fs/binfmt_misc/WSLInterop ]; then
  mkdir -p "$TMP/thr_win"
  "$MINGW" -O1 -I"$TN" test/e2e/thr_c/main.c "$TW/libthr.dll.a" -static -o "$TMP/thr_win/thr.exe"
  cp "$TW/thr.dll" "$TMP/thr_win/"
  run_in "$TMP/thr_win" "$TMP/out_thr_win.txt" timeout 120 ./thr.exe
  diff -u test/e2e/thr_c/expected.txt "$TMP/out_thr_win.txt"
  echo "e2e: C threads (Windows DLL) ok"
  # C# と同じく実行時に LoadLibrary で読み込み、FreeLibrary しても外れないこと
  "$MINGW" -O1 -Wall -I"$TN" test/e2e/thr_c/loadlib.c -static -o "$TMP/thr_win/loadlib.exe"
  run_in "$TMP/thr_win" "$TMP/out_thr_ll.txt" timeout 120 ./loadlib.exe
  diff -u test/e2e/thr_c/expected_loadlib.txt "$TMP/out_thr_ll.txt"
  echo "e2e: C threads (Windows LoadLibrary) ok"
else
  echo "e2e: C threads（Windows DLL）の確認をスキップ（DLL・mingw-w64・WSL 相互運用のいずれかが無い）"
fi

# Windows 側で動かすアプリ（C# / Rust）は、Windows の一時ディレクトリへコピーして実行する
# （Windows のツールは WSL のファイルシステム上だと遅く不安定なので）
WINROOT=""
if [ -e /proc/sys/fs/binfmt_misc/WSLInterop ] && [ -f "$W/hoge_core.dll" ]; then
  WTEMP=$(wslpath "$(cmd.exe /c 'echo %TEMP%' 2>/dev/null | tr -d '\r')")
  WINROOT="$WTEMP/spinbind-e2e"
  rm -rf "$WINROOT"
  scripts/export-windows-check.sh "$WINROOT" > /dev/null
fi

# Rust（Windows）: Windows 側の cargo.exe（既定の msvc ターゲット）で、DLL を raw-dylib で使う
WCARGO=""
if [ -n "$WINROOT" ]; then
  p=$(cmd.exe /c 'where cargo.exe' 2>/dev/null | tr -d '\r' | head -1)
  [ -n "$p" ] && WCARGO=$(wslpath "$p")
fi
if [ -n "$WCARGO" ]; then
  for app in $WIN_RUST_APPS; do
    run_in "$WINROOT/$app" "$TMP/out_wrs.txt" "$WCARGO" run -q
    diff -u "$app/expected.txt" "$TMP/out_wrs.txt"
    echo "e2e: Rust (Windows) $app ok"
  done
else
  echo "e2e: Rust（Windows）の確認をスキップ（DLL・WSL 相互運用・Windows 側の cargo のいずれかが無い）"
fi

# Rust（Linux から Windows 向けにクロスビルド）: gnu ターゲットで exe を作り、WSL 相互運用で実行する
if [ -n "$WINROOT" ] && command -v rustup > /dev/null 2>&1 &&
   rustup target list --installed 2>/dev/null | grep -qx x86_64-pc-windows-gnu; then
  for app in $WIN_RUST_APPS; do
    (cd "$app" && cargo build -q --target x86_64-pc-windows-gnu)
    d="$app/target/x86_64-pc-windows-gnu/debug"
    exe=$(sed -n 's/^name = "\(.*\)"$/\1/p' "$app/Cargo.toml" | head -1).exe
    run_in "$d" "$TMP/out_xgnu.txt" timeout 120 "./$exe"
    diff -u "$app/expected.txt" "$TMP/out_xgnu.txt"
    echo "e2e: Rust (Linux -> Windows gnu) $app ok"
  done
else
  echo "e2e: Rust（Linux から Windows 向け）の確認をスキップ（WSL 相互運用・rustup の x86_64-pc-windows-gnu ターゲットのいずれかが無い）"
fi

# C#: WSL の dotnet があればそれを、無ければ WSL 相互運用で Windows 側の dotnet.exe を使う
DOTNET=""
if command -v dotnet > /dev/null 2>&1; then
  DOTNET=dotnet
  CSROOT="$ROOT"
elif [ -n "$WINROOT" ] && [ -x "/mnt/c/Program Files/dotnet/dotnet.exe" ] &&
     "/mnt/c/Program Files/dotnet/dotnet.exe" --list-sdks 2>/dev/null | grep -q '^10\.'; then
  DOTNET="/mnt/c/Program Files/dotnet/dotnet.exe"
  CSROOT="$WINROOT"
fi
if [ -n "$DOTNET" ]; then
  for app in $CSHARP_APPS; do
    run_in "$CSROOT/$app" "$TMP/out_cs.txt" timeout 300 "$DOTNET" run
    diff -u "$app/expected.txt" "$TMP/out_cs.txt"
    echo "e2e: C# $app ok"
  done
else
  echo "e2e: C# の確認をスキップ（.NET 10 SDK が無い）"
fi

# Swift: swift（swiftly で入れたものなら ~/.local/share/swiftly）があれば、Linux の静的ライブラリをリンクして実行する。
# 標準エラーは捨てる（WSL では swift-driver が safeExec の警告を出す）
SWIFT=""
if command -v swift > /dev/null 2>&1; then
  SWIFT=swift
elif [ -x "${SWIFTLY_HOME_DIR:-$HOME/.local/share/swiftly}/bin/swift" ]; then
  SWIFT="${SWIFTLY_HOME_DIR:-$HOME/.local/share/swiftly}/bin/swift"
fi
if [ -n "$SWIFT" ]; then
  for app in $SWIFT_APPS; do
    run_in "$app" "$TMP/out_swift.txt" timeout 600 sh -c "\"$SWIFT\" run -q 2> /dev/null"
    diff -u "$app/expected.txt" "$TMP/out_swift.txt"
    echo "e2e: Swift $app ok"
  done
else
  echo "e2e: Swift の確認をスキップ（swift が無い）"
fi
