#!/usr/bin/env bash
set -euo pipefail

# X9 side step: rebuild the untested-files empty coverage maps that the shard
# run skipped (JEST_SKIP_UNTESTED_FILES=1), by running one shard-1 test file
# with coverage on and letting CoverageReporter._addUntestedFiles glob
# collectCoverageFrom. Merge keeps the shard run's real coverage and adds the
# side run's empty maps for files the shard never executed.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$ROOT"
# shellcheck source=scripts/jest-perf/lock.sh
source "$ROOT/scripts/jest-perf/lock.sh"

LABEL=side
MODE=warm
RUN=1
CACHE=/tmp/jest-perf/x9-cache
WORKERS=8
SHARD_FINAL="$ROOT/tests/coverage/coverage-final.json"
TEST_FILE="${X9_SIDE_TEST:-app/util/identity/hooks/useAuthentication/useSignOut.test.ts}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --label) LABEL=$2; shift 2 ;;
    --mode) MODE=$2; shift 2 ;;
    --run) RUN=$2; shift 2 ;;
    --cache) CACHE=$2; shift 2 ;;
    --workers) WORKERS=$2; shift 2 ;;
    --shard-final) SHARD_FINAL=$2; shift 2 ;;
    --test-file) TEST_FILE=$2; shift 2 ;;
    -*) echo "unknown flag: $1" >&2; exit 2 ;;
    *) echo "unexpected arg: $1" >&2; exit 2 ;;
  esac
done

[[ -f "$TEST_FILE" ]] || { echo "test file not found: $TEST_FILE" >&2; exit 2; }
[[ -f "$SHARD_FINAL" ]] || { echo "shard coverage-final not found: $SHARD_FINAL" >&2; exit 2; }

COVDIR=/tmp/jest-perf/coverage/x9-$LABEL-$RUN
LOG=/tmp/jest-perf/logs/x9-side-$LABEL-$MODE-$RUN.log
mkdir -p "$COVDIR" /tmp/jest-perf/logs /tmp/jest-perf/coverage
rm -f "$COVDIR/coverage-final.json"

unset JEST_SKIP_UNTESTED_FILES || true

acquire_lock "x9-side $LABEL $MODE run$RUN"
trap release_lock EXIT

CMD=(yarn jest --config jest.config.js "$TEST_FILE" --coverage --coverageReporters=json --coverageDirectory="$COVDIR" --cacheDirectory="$CACHE" --maxWorkers="$WORKERS" --silent --forceExit)

echo "=== x9-side $LABEL $MODE run $RUN: ${CMD[*]}" | tee "$LOG"
start=$(perl -MTime::HiRes=time -e 'print time')

set +e
env NODE_OPTIONS=--max-old-space-size=12288 "${CMD[@]}" >>"$LOG" 2>&1
status=$?
set -e

end=$(perl -MTime::HiRes=time -e 'print time')
wallSec=$(awk -v s="$start" -v e="$end" 'BEGIN { printf "%.2f", e - s }')

[[ -f "$COVDIR/coverage-final.json" ]] || { echo "side coverage-final missing; see $LOG" >&2; exit 2; }

COMMIT=$(git -C "$ROOT" rev-parse HEAD)
node "$ROOT/scripts/jest-perf/ledger.mjs" append \
  --exp x9-side --combo x9-side --shard unit --mode "side-$MODE" --run "$RUN" \
  --wallSec "$wallSec" --peakRssMB 0 --status "$status" \
  --commit "$COMMIT" --gateNa 1

node "$ROOT/scripts/jest-perf/merge-untested.mjs" \
  "$SHARD_FINAL" "$COVDIR/coverage-final.json" \
  "/tmp/jest-perf/coverage/x9-merged-$LABEL-$MODE-$RUN.json" | tee -a "$LOG"

node "$ROOT/scripts/jest-perf/coverageTotals.mjs" \
  "/tmp/jest-perf/coverage/x9-merged-$LABEL-$MODE-$RUN.json" \
  >"/tmp/jest-perf/coverage/x9-merged-$LABEL-$MODE-$RUN.totals.json"

node "$ROOT/scripts/jest-perf/scoreboard.mjs"

echo "side done: $LABEL $MODE run $RUN wall=${wallSec}s status=$status"
