#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$ROOT"
# shellcheck source=scripts/jest-perf/lock.sh
source "$ROOT/scripts/jest-perf/lock.sh"

EXP=""
SHARD=unit
DIFF_WITH=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --shard) SHARD=$2; shift 2 ;;
    --diff) DIFF_WITH=$2; shift 2 ;;
    -*) echo "unknown flag: $1" >&2; exit 2 ;;
    *) [[ -z "$EXP" ]] || { echo "unexpected arg: $1" >&2; exit 2; }; EXP=$1; shift ;;
  esac
done

[[ -n "$EXP" ]] || { echo "usage: mock-audit.sh <exp> [--shard unit|cv] [--diff <baselineExp>]" >&2; exit 2; }
[[ "$SHARD" == unit || "$SHARD" == cv ]] || { echo "--shard must be unit or cv" >&2; exit 2; }

AUDIT_BASE=/tmp/jest-perf/mock-audit
RAW_DIR=$AUDIT_BASE/$EXP-$SHARD/raw
SUMMARY=$AUDIT_BASE/$EXP-$SHARD.summary.txt
LOG=/tmp/jest-perf/logs/mock-audit-$EXP-$SHARD.log
RESULT_JSON=$AUDIT_BASE/$EXP-$SHARD.jest.json

acquire_lock "mock-audit $EXP $SHARD"
trap release_lock EXIT

rm -rf "$RAW_DIR"
mkdir -p "$RAW_DIR" "$AUDIT_BASE"
rm -f "$RESULT_JSON" "$SUMMARY"

export JEST_MOCK_AUDIT_DIR=$RAW_DIR

if [[ "$SHARD" == unit ]]; then
  CMD=(yarn test:unit --config="$ROOT/scripts/jest-perf/mock-audit/jest.config.unit.cjs" --shard=1/10 --maxWorkers=3 --workerIdleMemoryLimit=2GB --forceExit --silent --coverage=false --json --outputFile="$RESULT_JSON" --cacheDirectory=/tmp/jest-perf/mock-audit-cache)
  RUN_ENV=(NODE_OPTIONS=--max-old-space-size=12288)
else
  CMD=(yarn jest -c "$ROOT/scripts/jest-perf/mock-audit/jest.config.view.cjs" --no-watchman --silent --coverage --testPathPatterns='.*\.view(\..*)?\.test\.(ts|tsx|js|jsx)$' --shard=6/6 --forceExit --coverage=false --json --outputFile="$RESULT_JSON" --cacheDirectory=/tmp/jest-perf/mock-audit-cache)
  RUN_ENV=(TEST_OS=ios NODE_OPTIONS=--max-old-space-size=12288)
fi

echo "=== mock-audit $EXP $SHARD: ${CMD[*]}"
set +e
env "${RUN_ENV[@]}" "${CMD[@]}" >"$LOG" 2>&1
status=$?
set -e
unset JEST_MOCK_AUDIT_DIR

node "$ROOT/scripts/jest-perf/mock-audit/report.mjs" --dir "$RAW_DIR" --summary "$SUMMARY" >"$AUDIT_BASE/$EXP-$SHARD.report.txt"

if [[ -n "$DIFF_WITH" ]]; then
  BASE_SUMMARY=$AUDIT_BASE/$DIFF_WITH-$SHARD.summary.txt
  [[ -f "$BASE_SUMMARY" ]] || { echo "no baseline summary at $BASE_SUMMARY" >&2; exit 2; }
  node "$ROOT/scripts/jest-perf/mock-audit/report.mjs" --diff "$BASE_SUMMARY" --summary "$SUMMARY" --out "$AUDIT_BASE/$EXP-$SHARD.diff.txt"
fi

COUNTS=$(node -e "
const fs = require('fs');
try {
  const d = JSON.parse(fs.readFileSync('$RESULT_JSON', 'utf8'));
  console.log(JSON.stringify({passed: d.numPassedTests, failed: d.numFailedTests, total: d.numTotalTests}));
} catch { console.log(JSON.stringify({passed: null, failed: null, total: null})); }
")
echo "mock-audit done: exp=$EXP shard=$SHARD status=$status counts=$COUNTS"
echo "summary: $SUMMARY"
