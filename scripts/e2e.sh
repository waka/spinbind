#!/bin/sh
# examples/core から バインディングを生成し、C のホストで共有 / 静的ライブラリの両方を確認する。
# spinel / spin が PATH に無い場合は SPINEL_PATH で場所を指定する。
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
if [ -n "${SPINEL_PATH:-}" ]; then
  d=$SPINEL_PATH; [ -d "$d" ] || d=$(dirname "$d")
  [ -x "$d/bin/spin" ] && d="$d/bin"
  PATH="$d:$PATH"; export PATH
fi
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

(cd examples/core && spin run spinbind)

N="$ROOT/examples/bindings/native"
C="$ROOT/examples/app/c"
cc -O1 -Wall -I"$N" "$C/main.c" -L"$N" -lhoge_core -Wl,-rpath,"$N" -lpthread -o "$TMP/host_so"
cc -O1 -Wall -I"$N" "$C/main.c" "$N/libhoge_core.a" $(cat "$N/hoge_core.libs") -lpthread -o "$TMP/host_a"
for v in so a; do
  "$TMP/host_$v" | tr '\000' ' ' > "$TMP/out_$v.txt"
  diff -u "$C/expected.txt" "$TMP/out_$v.txt"
  echo "e2e: C host ($v) ok"
done
