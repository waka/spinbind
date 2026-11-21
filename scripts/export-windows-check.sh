#!/bin/sh
# Windows 側で C# と Rust の動作確認をするのに必要なファイルを、相対位置を保ったまま DEST にコピーする。
# 先に scripts/e2e.sh（または各コアで spin run spinbind）を実行して DLL とコードを生成しておく。
#   例: scripts/export-windows-check.sh /mnt/c/Users/<name>/spinbind-check
set -eu
[ $# -eq 1 ] || { echo "usage: $0 DEST" >&2; exit 2; }
cd "$(dirname "$0")/.."
DEST=$1
for p in examples/bindings/csharp examples/bindings/rust examples/bindings/native/win-x64 examples/app/csharp examples/app/rust \
         test/e2e/kinds_core/bindings/csharp test/e2e/kinds_core/bindings/rust test/e2e/kinds_core/bindings/native/win-x64 \
         test/e2e/kinds_csharp test/e2e/kinds_rust \
         test/e2e/objs_core/bindings/csharp test/e2e/objs_core/bindings/rust test/e2e/objs_core/bindings/native/win-x64 \
         test/e2e/objs_csharp test/e2e/objs_rust \
         test/e2e/thr_core/bindings/csharp test/e2e/thr_core/bindings/rust test/e2e/thr_core/bindings/native/win-x64 \
         test/e2e/thr_csharp test/e2e/thr_rust; do
  [ -e "$p" ] || { echo "$p がありません（先にバインディングを生成してください）" >&2; exit 1; }
  mkdir -p "$DEST/$p"
  # ビルド結果（C# の bin/ obj/、Rust の target/）は持っていかない
  (cd "$p" && find . -path ./bin -prune -o -path ./obj -prune -o -path ./target -prune -o -type f -print) | while read -r f; do
    mkdir -p "$DEST/$p/$(dirname "$f")"
    cp "$p/$f" "$DEST/$p/$f"
  done
done
echo "コピーしました: $DEST"
echo "Windows で次を実行し、出力を expected.txt と比べてください:"
printf '%s\n' '  cd examples\app\csharp; dotnet run' '  cd test\e2e\kinds_csharp; dotnet run' '  cd test\e2e\objs_csharp; dotnet run' \
              '  cd test\e2e\thr_csharp; dotnet run' \
              '  cd examples\app\rust; cargo run' '  cd test\e2e\kinds_rust; cargo run' '  cd test\e2e\objs_rust; cargo run' \
              '  cd test\e2e\thr_rust; cargo run'
