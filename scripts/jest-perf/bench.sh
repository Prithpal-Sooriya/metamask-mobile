#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$ROOT"
# shellcheck source=scripts/jest-perf/lock.sh
source "$ROOT/scripts/jest-perf/lock.sh"

EXP=""
SHARD=unit
MODE=warm
RUNS=1
COMBO=""
EXTRA_ENV=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --shard) SHARD=$2; shift 2 ;;
    --mode) MODE=$2; shift 2 ;;
    --runs) RUNS=$2; shift 2 ;;
    --combo) COMBO=$2; shift 2 ;;
    --extra-env) EXTRA_ENV=$2; shift 2 ;;
    -*) echo "unknown flag: $1" >&2; exit 2 ;;
    *) [[ -z "$EXP" ]] || { echo "unexpected arg: $1" >&2; exit 2; }; EXP=$1; shift ;;
  esac
done

[[ -n "$EXP" ]] || { echo "usage: bench.sh <exp> [--shard unit|cv] [--mode cold|warm|warm-nocov] [--runs N] [--combo id,id]" >&2; exit 2; }
[[ "$SHARD" == unit || "$SHARD" == cv ]] || { echo "--shard must be unit or cv" >&2; exit 2; }
[[ "$MODE" == cold || "$MODE" == warm || "$MODE" == warm-nocov ]] || { echo "--mode must be cold, warm or warm-nocov" >&2; exit 2; }
[[ "$RUNS" =~ ^[0-9]+$ ]] || { echo "--runs must be a number" >&2; exit 2; }
[[ -n "$COMBO" ]] || COMBO="$EXP"

COMMIT=$(git -C "$ROOT" rev-parse HEAD)
CACHE=/tmp/jest-perf/$EXP-cache

acquire_lock "bench $EXP $SHARD $MODE"
trap release_lock EXIT

for run in $(seq 1 "$RUNS"); do
  LOG=/tmp/jest-perf/logs/$EXP-$SHARD-$MODE-$run.log
  RESULT_JSON=/tmp/jest-perf/results/$EXP-$SHARD-$MODE-$run.json
  RSS_TMP=/tmp/jest-perf/logs/.rss-$EXP-$SHARD-$MODE-$run.tmp
  rm -f "$RESULT_JSON" "$RSS_TMP"

  if [[ "$MODE" == cold ]]; then
    rm -rf "$CACHE"
  fi

  if [[ "$SHARD" == unit ]]; then
    CMD=(yarn test:unit --shard=1/10 --maxWorkers=3 --workerIdleMemoryLimit=2GB --forceExit --silent --coverageReporters=json --json --outputFile="$RESULT_JSON" --cacheDirectory="$CACHE")
    RUN_ENV=(NODE_OPTIONS=--max-old-space-size=12288)
  else
    CMD=(yarn test:view:coverage --shard=6/6 --forceExit --silent --coverageReporters=json --json --outputFile="$RESULT_JSON" --cacheDirectory="$CACHE")
    RUN_ENV=(TEST_OS=ios NODE_OPTIONS=--max-old-space-size=12288)
  fi
  if [[ -n "$EXTRA_ENV" ]]; then
    RUN_ENV+=("$EXTRA_ENV")
  fi
  if [[ "$MODE" == warm-nocov ]]; then
    CMD+=(--coverage=false)
  fi

  echo "=== ${EXP} ${SHARD} ${MODE} run ${run}: ${CMD[*]}" | tee -a "$LOG"
  start=$(perl -MTime::HiRes=time -e 'print time')

  env "${RUN_ENV[@]}" "${CMD[@]}" >"$LOG" 2>&1 &
  jest_pid=$!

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
  sampler_pid=$!

  set +e
  wait "$jest_pid"
  status=$?
  set -e
  wait "$sampler_pid" || true

  end=$(perl -MTime::HiRes=time -e 'print time')
  wallSec=$(awk -v s="$start" -v e="$end" 'BEGIN { printf "%.2f", e - s }')
  peakKB=$(cat "$RSS_TMP" 2>/dev/null || echo 0)
  rm -f "$RSS_TMP"
  peakRssMB=$(awk -v kb="$peakKB" 'BEGIN { printf "%.0f", kb / 1024 }')

  node "$ROOT/scripts/jest-perf/ledger.mjs" append \
    --exp "$EXP" --combo "$COMBO" --shard "$SHARD" --mode "$MODE" --run "$run" \
    --wallSec "$wallSec" --peakRssMB "$peakRssMB" --status "$status" \
    --resultJson "$RESULT_JSON" --commit "$COMMIT"

  if [[ -f "$ROOT/tests/coverage/coverage-final.json" && "$MODE" != warm-nocov ]]; then
    cp "$ROOT/tests/coverage/coverage-final.json" "/tmp/jest-perf/coverage/$EXP-$SHARD-$MODE-$run.final.json"
    node "$ROOT/scripts/jest-perf/coverageTotals.mjs" "$ROOT/tests/coverage/coverage-final.json" \
      >"/tmp/jest-perf/coverage/$EXP-$SHARD-$MODE-$run.totals.json"
  fi

  node "$ROOT/scripts/jest-perf/scoreboard.mjs"
done

echo "bench done: $EXP $SHARD $MODE x$RUNS"
