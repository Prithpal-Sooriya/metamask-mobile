#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)

SHARD=unit
OUT=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --shard) SHARD=$2; shift 2 ;;
    --out) OUT=$2; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ "$SHARD" == unit || "$SHARD" == cv ]] || { echo "--shard must be unit or cv" >&2; exit 2; }
[[ -n "$OUT" ]] || OUT=/tmp/jest-perf/listtests/$SHARD.txt

mkdir -p "$(dirname "$OUT")"

if [[ "$SHARD" == unit ]]; then
  yarn --cwd "$ROOT" test:unit --shard=1/10 --listTests >"$OUT.raw" 2>/dev/null
else
  TEST_OS=ios yarn --cwd "$ROOT" test:view:coverage --shard=6/6 --listTests >"$OUT.raw" 2>/dev/null
fi

sed "s|^$ROOT/||" "$OUT.raw" | sort >"$OUT"
rm -f "$OUT.raw"
echo "$SHARD: $(wc -l <"$OUT" | tr -d ' ') test files -> $OUT"
