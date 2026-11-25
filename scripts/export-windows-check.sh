#!/bin/sh
# Copies the files needed to check C# and Rust on Windows into DEST, keeping relative paths.
# Run scripts/e2e.sh (or spin run spinbind in each core) first to generate the DLLs and code.
#   e.g. scripts/export-windows-check.sh /mnt/c/Users/<name>/spinbind-check
set -eu
[ $# -eq 1 ] || { echo "usage: $0 DEST" >&2; exit 2; }
cd "$(dirname "$0")/.."
DEST=$1
. scripts/apps.sh
paths=""
for b in $WIN_BINDINGS; do paths="$paths $b/csharp $b/rust $b/native/win-x64"; done
for p in $paths $CSHARP_APPS $WIN_RUST_APPS; do
  [ -e "$p" ] || { echo "$p not found (generate the bindings first)" >&2; exit 1; }
  mkdir -p "$DEST/$p"
  # Skip build output (C# bin/ obj/, Rust target/)
  (cd "$p" && find . -path ./bin -prune -o -path ./obj -prune -o -path ./target -prune -o -type f -print) | while read -r f; do
    mkdir -p "$DEST/$p/$(dirname "$f")"
    cp "$p/$f" "$DEST/$p/$f"
  done
done
echo "copied to: $DEST"
echo "on Windows, run the following and compare the output with expected.txt:"
for app in $CSHARP_APPS; do printf '  cd %s; dotnet run\n' "$(echo "$app" | tr / '\\')"; done
for app in $WIN_RUST_APPS; do printf '  cd %s; cargo run\n' "$(echo "$app" | tr / '\\')"; done
