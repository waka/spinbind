#!/bin/sh
# Windows 側で C# と Rust の動作確認をするのに必要なファイルを、相対位置を保ったまま DEST にコピーする。
# 先に scripts/e2e.sh（または各コアで spin run spinbind）を実行して DLL とコードを生成しておく。
#   例: scripts/export-windows-check.sh /mnt/c/Users/<name>/spinbind-check
set -eu
[ $# -eq 1 ] || { echo "usage: $0 DEST" >&2; exit 2; }
cd "$(dirname "$0")/.."
DEST=$1
. scripts/apps.sh
paths=""
for b in $WIN_BINDINGS; do paths="$paths $b/csharp $b/rust $b/native/win-x64"; done
for p in $paths $CSHARP_APPS $WIN_RUST_APPS; do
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
for app in $CSHARP_APPS; do printf '  cd %s; dotnet run\n' "$(echo "$app" | tr / '\\')"; done
for app in $WIN_RUST_APPS; do printf '  cd %s; cargo run\n' "$(echo "$app" | tr / '\\')"; done
