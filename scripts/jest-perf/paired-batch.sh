#!/usr/bin/env bash
set -euo pipefail

# X9 paired verdict batch: one lock hold containing a same-hour baseline-check
# unit warm run on a p0-equivalent tree (package.json stashed so the x9 patch
# resolution is out of the picture) followed by a fresh x9 unit warm x3 with
# JEST_SKIP_UNTESTED_FILES=1. Both caches are already warm. Load is recorded
# around each run.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$ROOT"
# shellcheck source=scripts/jest-perf/lock.sh
source "$ROOT/scripts/jest-perf/lock.sh"

run_one() {
  local EXP=$1 RUN=$2 EXTRA=${3:-}
  local LOG=/tmp/jest-perf/logs/$EXP-unit-warm-$RUN.log
  local RESULT_JSON=/tmp/jest-perf/results/$EXP-unit-warm-$RUN.json
  local RSS_TMP=/tmp/jest-perf/logs/.rss-$EXP-unit-warm-$RUN.tmp
  local CACHE=/tmp/jest-perf/$EXP-cache
  rm -f "$RESULT_JSON" "$RSS_TMP"

  local CMD=(yarn test:unit --shard=1/10 --maxWorkers=3 --workerIdleMemoryLimit=2GB --forceExit --silent --coverageReporters=json --json --outputFile="$RESULT_JSON" --cacheDirectory="$CACHE")
  local RUN_ENV=(NODE_OPTIONS=--max-old-space-size=12288)
  if [[ -n "$EXTRA" ]]; then
    RUN_ENV+=("$EXTRA")
  fi

  echo "=== $EXP unit warm run $RUN: ${CMD[*]} (extra: ${EXTRA:-none})"
  echo "load before: $(uptime)"
  local start=$(perl -MTime::HiRes=time -e 'print time')

  env "${RUN_ENV[@]}" "${CMD[@]}" >"$LOG" 2>&1 &
  local jest_pid=$!

  (
    peak=0
    while kill -0 "$jest_pid" 2>/dev/null; do
      cur=$(ps -axo pid=,ppid=,rss= | awk -v root="$jest_pid" '
        { p[NR]=$1; q[NR]=$2; r[NR]=$3 }
        END {
          mark[root]=1
          changed=1
          while (changed) {
            changed=0
            for (i=1; i<=NR; i++) if (!mark[p[i]] && mark[q[i]]) { mark[p[i]]=1; changed=1 }
          }
          best=0
          for (i=1; i<=NR; i++) if (mark[p[i]] && p[i]!=root && r[i]+0>best) best=r[i]+0
          print best
        }')
      cur=${cur:-0}
      if (( cur > peak )); then peak=$cur; fi
      sleep 1
    done
    echo "$peak" >"$RSS_TMP"
  ) &
  local sampler_pid=$!

  set +e
  wait "$jest_pid"
  local status=$?
  set -e
  wait "$sampler_pid" || true

  local end=$(perl -MTime::HiRes=time -e 'print time')
  local wallSec=$(awk -v s="$start" -v e="$end" 'BEGIN { printf "%.2f", e - s }')
  local peakKB=$(cat "$RSS_TMP" 2>/dev/null || echo 0)
  rm -f "$RSS_TMP"
  local peakRssMB=$(awk -v kb="$peakKB" 'BEGIN { printf "%.0f", kb / 1024 }')
  echo "load after: $(uptime)"

  local COMMIT=$(git -C "$ROOT" rev-parse HEAD)
  node "$ROOT/scripts/jest-perf/ledger.mjs" append \
    --exp "$EXP" --combo "$EXP" --shard unit --mode warm --run "$RUN" \
    --wallSec "$wallSec" --peakRssMB "$peakRssMB" --status "$status" \
    --resultJson "$RESULT_JSON" --commit "$COMMIT"

  if [[ -f "$ROOT/tests/coverage/coverage-final.json" ]]; then
    cp "$ROOT/tests/coverage/coverage-final.json" "/tmp/jest-perf/coverage/$EXP-unit-warm-$RUN.final.json"
    node "$ROOT/scripts/jest-perf/coverageTotals.mjs" "$ROOT/tests/coverage/coverage-final.json" \
      >"/tmp/jest-perf/coverage/$EXP-unit-warm-$RUN.totals.json"
  fi

  node "$ROOT/scripts/jest-perf/scoreboard.mjs"
}

acquire_lock "x9 paired verdict batch"
trap release_lock EXIT

echo "=== phase 1: baseline-check unit warm (p0-equivalent tree) $(date -u)"
git stash push -m "x9 paired batch pkg stash" -- package.json
git status --porcelain package.json || true
run_one baseline-check 2 ""
git stash pop

echo "=== phase 2: x9 unit warm x3 (fresh trio) $(date -u)"
run_one x9 4 "JEST_SKIP_UNTESTED_FILES=1"
run_one x9 5 "JEST_SKIP_UNTESTED_FILES=1"
run_one x9 6 "JEST_SKIP_UNTESTED_FILES=1"

echo "paired batch done $(date -u)"
