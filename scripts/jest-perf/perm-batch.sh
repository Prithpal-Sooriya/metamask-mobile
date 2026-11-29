#!/usr/bin/env bash
set -euo pipefail

# usage: perm-batch.sh <exp> --shard unit|cv [--x9] [--aot unit|view] [--no-baseline-check]
# One lock hold: optional AOT build, cold x1, warm x3 (x9 env + side steps when
# --x9), then a baseline-check warm on the p0 jest.config.js.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$ROOT"
source "$ROOT/scripts/jest-perf/lock.sh"

EXP=""
SHARD=unit
X9=0
AOT=""
BASELINE_CHECK=1
ONLY_BASELINE=0
REF_EXP=baseline-check

while [[ $# -gt 0 ]]; do
  case "$1" in
    --shard) SHARD=$2; shift 2 ;;
    --x9) X9=1; shift ;;
    --aot) AOT=$2; shift 2 ;;
    --no-baseline-check) BASELINE_CHECK=0; shift ;;
    --only-baseline) ONLY_BASELINE=1; BASELINE_CHECK=1; shift ;;
    --ref-name) REF_EXP=$2; shift 2 ;;
    -*) echo "unknown flag: $1" >&2; exit 2 ;;
    *) [[ -z "$EXP" ]] || { echo "unexpected arg: $1" >&2; exit 2; }; EXP=$1; shift ;;
  esac
done
[[ -n "$EXP" ]] || { echo "usage: perm-batch.sh <exp> --shard unit|cv [--x9] [--aot unit|view] [--no-baseline-check]" >&2; exit 2; }
[[ "$SHARD" == unit || "$SHARD" == cv ]] || { echo "--shard must be unit or cv" >&2; exit 2; }

CACHE=/tmp/jest-perf/$EXP-cache
COMMIT=$(git -C "$ROOT" rev-parse HEAD)

run_one() {
  local EXP=$1 RUN_MODE=$2 RUN=$3 RUN_SHARD=$4 EXTRA=${5:-}
  local LOG=/tmp/jest-perf/logs/$EXP-$RUN_SHARD-$RUN_MODE-$RUN.log
  local RESULT_JSON=/tmp/jest-perf/results/$EXP-$RUN_SHARD-$RUN_MODE-$RUN.json
  local RSS_TMP=/tmp/jest-perf/logs/.rss-$EXP-$RUN_SHARD-$RUN_MODE-$RUN.tmp
  local RUN_CACHE=/tmp/jest-perf/$EXP-cache
  rm -f "$RESULT_JSON" "$RSS_TMP"
  if [[ "$RUN_MODE" == cold ]]; then rm -rf "$RUN_CACHE"; fi

  if [[ "$RUN_SHARD" == unit ]]; then
    local CMD=(yarn test:unit --shard=1/10 --maxWorkers=3 --workerIdleMemoryLimit=2GB --forceExit --silent --coverageReporters=json --json --outputFile="$RESULT_JSON" --cacheDirectory="$RUN_CACHE")
    local RUN_ENV=(NODE_OPTIONS=--max-old-space-size=12288)
  else
    local CMD=(yarn test:view:coverage --shard=6/6 --forceExit --silent --coverageReporters=json --json --outputFile="$RESULT_JSON" --cacheDirectory="$RUN_CACHE")
    local RUN_ENV=(TEST_OS=ios NODE_OPTIONS=--max-old-space-size=12288)
  fi
  if [[ -n "$EXTRA" ]]; then RUN_ENV+=("$EXTRA"); fi

  echo "=== $EXP $RUN_SHARD $RUN_MODE run $RUN: load $(uptime)" | tee -a "$LOG"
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

  node "$ROOT/scripts/jest-perf/ledger.mjs" append \
    --exp "$EXP" --combo "$EXP" --shard "$RUN_SHARD" --mode "$RUN_MODE" --run "$RUN" \
    --wallSec "$wallSec" --peakRssMB "$peakRssMB" --status "$status" \
    --resultJson "$RESULT_JSON" --commit "$COMMIT"

  if [[ -f "$ROOT/tests/coverage/coverage-final.json" && "$RUN_MODE" != warm-nocov ]]; then
    cp "$ROOT/tests/coverage/coverage-final.json" "/tmp/jest-perf/coverage/$EXP-$RUN_SHARD-$RUN_MODE-$RUN.final.json"
    node "$ROOT/scripts/jest-perf/coverageTotals.mjs" "$ROOT/tests/coverage/coverage-final.json" \
      >"/tmp/jest-perf/coverage/$EXP-$RUN_SHARD-$RUN_MODE-$RUN.totals.json"
  fi
  node "$ROOT/scripts/jest-perf/scoreboard.mjs"
  echo "=== $EXP $RUN_SHARD $RUN_MODE run $RUN done: wall=${wallSec}s status=$status load $(uptime)"
}

side_step() {
  local RUN_MODE=$1 RUN=$2
  local COVDIR=/tmp/jest-perf/coverage/$EXP-side-$RUN_MODE-$RUN
  local LOG=/tmp/jest-perf/logs/$EXP-side-$RUN_MODE-$RUN.log
  local TEST_FILE="${X9_SIDE_TEST:-app/util/identity/hooks/useAuthentication/useSignOut.test.ts}"
  local SHARD_FINAL=/tmp/jest-perf/coverage/$EXP-unit-$RUN_MODE-$RUN.final.json
  [[ -f "$SHARD_FINAL" ]] || { echo "shard final missing: $SHARD_FINAL" >&2; exit 2; }
  mkdir -p "$COVDIR" /tmp/jest-perf/coverage
  rm -f "$COVDIR/coverage-final.json"
  local CMD=(yarn jest --config jest.config.js "$TEST_FILE" --coverage --coverageReporters=json --coverageDirectory="$COVDIR" --cacheDirectory="$CACHE" --maxWorkers=8 --silent --forceExit)
  echo "=== $EXP side $RUN_MODE run $RUN: ${CMD[*]}" | tee "$LOG"
  local start=$(perl -MTime::HiRes=time -e 'print time')
  set +e
  env -u JEST_SKIP_UNTESTED_FILES NODE_OPTIONS=--max-old-space-size=12288 "${CMD[@]}" >>"$LOG" 2>&1
  local status=$?
  set -e
  local end=$(perl -MTime::HiRes=time -e 'print time')
  local wallSec=$(awk -v s="$start" -v e="$end" 'BEGIN { printf "%.2f", e - s }')
  [[ -f "$COVDIR/coverage-final.json" ]] || { echo "side coverage-final missing; see $LOG" >&2; exit 2; }
  node "$ROOT/scripts/jest-perf/ledger.mjs" append \
    --exp "$EXP-side" --combo "$EXP" --shard unit --mode "side-$RUN_MODE" --run "$RUN" \
    --wallSec "$wallSec" --peakRssMB 0 --status "$status" --resultJson "" \
    --commit "$COMMIT" --gateNa 1
  node "$ROOT/scripts/jest-perf/merge-untested.mjs" \
    "$SHARD_FINAL" "$COVDIR/coverage-final.json" \
    "/tmp/jest-perf/coverage/$EXP-merged-$RUN_MODE-$RUN.json" >>"$LOG" 2>&1
  node "$ROOT/scripts/jest-perf/coverageTotals.mjs" \
    "/tmp/jest-perf/coverage/$EXP-merged-$RUN_MODE-$RUN.json" \
    >"/tmp/jest-perf/coverage/$EXP-merged-$RUN_MODE-$RUN.totals.json"
  node "$ROOT/scripts/jest-perf/scoreboard.mjs"
  echo "=== $EXP side $RUN_MODE run $RUN done: wall=${wallSec}s status=$status"
}

aot_build() {
  local KIND=$1
  local LOG=/tmp/jest-perf/logs/$EXP-aot-build-$KIND.log
  local start=$(perl -MTime::HiRes=time -e 'print time')
  if [[ "$KIND" == view ]]; then
    TEST_OS=ios node "$ROOT/scripts/jest-perf/aot/build.mjs" view >"$LOG" 2>&1
  else
    node "$ROOT/scripts/jest-perf/aot/build.mjs" unit >"$LOG" 2>&1
  fi
  local end=$(perl -MTime::HiRes=time -e 'print time')
  local wallSec=$(awk -v s="$start" -v e="$end" 'BEGIN { printf "%.2f", e - s }')
  echo "$EXP aot build $KIND wallSec=$wallSec" | tee -a /tmp/jest-perf/logs/$EXP-aot-build.summary
  echo "=== $EXP aot build $KIND done: ${wallSec}s"
}

acquire_lock "perm-batch $EXP $SHARD"
trap release_lock EXIT

echo "=== perm-batch $EXP $SHARD start $(date -u) load $(uptime)"

if [[ "$ONLY_BASELINE" == 1 ]]; then
  echo "=== $REF_EXP only $SHARD warm (p0 jest.config.js) $(date -u)"
  git -C "$ROOT" checkout perf/jest-p0 -- jest.config.js
  restore() { git -C "$ROOT" checkout HEAD -- jest.config.js; }
  trap 'restore; release_lock' EXIT
  run_one "$REF_EXP" warm 9 "$SHARD" ""
  restore
  trap release_lock EXIT
  echo "=== perm-batch $EXP $SHARD done $(date -u) load $(uptime)"
  exit 0
fi

if [[ -n "$AOT" ]]; then
  aot_build "$AOT"
fi

X9ENV=""
if [[ "$X9" == 1 ]]; then X9ENV="JEST_SKIP_UNTESTED_FILES=1"; fi

run_one "$EXP" cold 1 "$SHARD" "$X9ENV"
if [[ "$X9" == 1 && "$SHARD" == unit ]]; then side_step cold 1; fi

run_one "$EXP" warm 1 "$SHARD" "$X9ENV"
run_one "$EXP" warm 2 "$SHARD" "$X9ENV"
run_one "$EXP" warm 3 "$SHARD" "$X9ENV"
if [[ "$X9" == 1 && "$SHARD" == unit ]]; then side_step warm 3; fi

if [[ "$BASELINE_CHECK" == 1 ]]; then
  echo "=== $REF_EXP $SHARD warm (p0 jest.config.js) $(date -u)"
  git -C "$ROOT" checkout perf/jest-p0 -- jest.config.js
  restore() { git -C "$ROOT" checkout HEAD -- jest.config.js; }
  trap 'restore; release_lock' EXIT
  run_one "$REF_EXP" warm 9 "$SHARD" ""
  restore
  trap release_lock EXIT
fi

echo "=== perm-batch $EXP $SHARD done $(date -u) load $(uptime)"
