#!/usr/bin/env bash
set -euo pipefail

# usage: ci-replica.sh <extras|pair|merge|run-unit|run-cv|cleanup> [args]
#   extras                 - timed cold AOT builds (unit+view), final mirror build, timed X9 side step
#   pair unit <N>          - ci-base then ci-stack unit shard N/10, one lock hold
#   pair cv <N>            - ci-base then ci-stack cv shard N/6, one lock hold
#   merge <base|stack> <unit|cv> - rebuild tests/coverage shard jsons and time yarn test:merge-coverage
#   run-unit <first> <last> - pair unit N for N in first..last
#   run-base-unit <first> <last> - ci-base unit shard N only, one lock hold each, yielding between
#   run-base-cv <first> <last> - ci-base cv shard N only
#   run-cv <first> <last>
#   cleanup                - delete all ci-replica shard caches

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
BASE_TREE=${CI_BASE_TREE:-/Users/prithpalsooriya/.paseo/worktrees/0fjavq8f/jest-p0}
COVDIR=/tmp/jest-perf/coverage/ci
SUMMARY=/tmp/jest-perf/logs/ci-replica.summary
X9_SIDE_TEST=${X9_SIDE_TEST:-app/util/identity/hooks/useAuthentication/useSignOut.test.ts}

source "$ROOT/scripts/jest-perf/lock.sh"

log_line() {
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $*" | tee -a "$SUMMARY"
}

rss_sample() {
  local jest_pid=$1 rss_tmp=$2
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
  echo "$peak" >"$rss_tmp"
}

run_shard() {
  local TREE=$1 EXP=$2 JOB=$3 N=$4
  local CACHE=/tmp/jest-perf/ci-$EXP-$JOB-$N-cache
  local LOG=/tmp/jest-perf/logs/ci-$EXP-$JOB-$N.log
  local RESULT_JSON=/tmp/jest-perf/results/ci-$EXP-$JOB-$N.json
  local RSS_TMP=/tmp/jest-perf/logs/.rss-ci-$EXP-$JOB-$N.tmp
  rm -f "$RESULT_JSON" "$RSS_TMP"
  rm -rf "$CACHE"
  mkdir -p "$COVDIR"

  local CMD RUN_ENV
  if [[ "$JOB" == unit ]]; then
    CMD=(yarn test:unit --shard=$N/10 --maxWorkers=3 --workerIdleMemoryLimit=2GB --forceExit --silent --coverageReporters=json --json --outputFile="$RESULT_JSON" --cacheDirectory="$CACHE")
    RUN_ENV=(NODE_OPTIONS=--max-old-space-size=12288)
  else
    CMD=(yarn test:view:ci --shard=$N/6 --json --outputFile="$RESULT_JSON" --cacheDirectory="$CACHE")
    RUN_ENV=(NODE_OPTIONS=--max-old-space-size=12288)
  fi
  if [[ "$EXP" == ci-stack && "$JOB" == unit ]]; then
    RUN_ENV+=(JEST_SKIP_UNTESTED_FILES=1)
  fi

  echo "=== ci $EXP $JOB-$N: ${CMD[*]} (env: ${RUN_ENV[*]})" | tee "$LOG"
  local start=$(perl -MTime::HiRes=time -e 'print time')
  (cd "$TREE" && env "${RUN_ENV[@]}" "${CMD[@]}" >>"$LOG" 2>&1) &
  local jest_pid=$!
  rss_sample "$jest_pid" "$RSS_TMP" &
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
  rm -rf "$CACHE"

  local COMMIT
  COMMIT=$(git -C "$TREE" rev-parse HEAD)
  node "$ROOT/scripts/jest-perf/ledger.mjs" append \
    --exp "$EXP" --combo "$EXP" --shard "$JOB-$N" --mode cold --run 1 \
    --wallSec "$wallSec" --peakRssMB "$peakRssMB" --status "$status" \
    --resultJson "$RESULT_JSON" --commit "$COMMIT" --gateNa 1

  if [[ -f "$TREE/tests/coverage/coverage-final.json" ]]; then
    cp "$TREE/tests/coverage/coverage-final.json" "$COVDIR/$EXP-$JOB-$N.json"
    node "$ROOT/scripts/jest-perf/coverageTotals.mjs" "$COVDIR/$EXP-$JOB-$N.json" \
      >"$COVDIR/$EXP-$JOB-$N.totals.json"
    if [[ "$EXP" == ci-stack && "$JOB" == unit ]]; then
      node "$ROOT/scripts/jest-perf/merge-untested.mjs" \
        "$COVDIR/$EXP-$JOB-$N.json" "$COVDIR/ci-stack-side.json" \
        "$COVDIR/$EXP-$JOB-$N.x9.json" >>"$LOG" 2>&1
      node "$ROOT/scripts/jest-perf/coverageTotals.mjs" "$COVDIR/$EXP-$JOB-$N.x9.json" \
        >"$COVDIR/$EXP-$JOB-$N.x9.totals.json"
    fi
  fi
  node "$ROOT/scripts/jest-perf/scoreboard.mjs"
  log_line "shard $EXP $JOB-$N wall=${wallSec}s status=$status rss=${peakRssMB}MB load-after=$(uptime | sed 's/.*load averages/load/')"
}

pair() {
  local JOB=$1 N=$2
  acquire_lock "ci-replica pair $JOB-$N"
  trap release_lock EXIT
  log_line "pair $JOB-$N start load=$(uptime | sed 's/.*load averages/load/')"
  run_shard "$BASE_TREE" ci-base "$JOB" "$N"
  run_shard "$ROOT" ci-stack "$JOB" "$N"
  log_line "pair $JOB-$N done load=$(uptime | sed 's/.*load averages/load/')"
  release_lock
  trap - EXIT
}

stack_shard() {
  local JOB=$1 N=$2
  acquire_lock "ci-replica stack $JOB-$N"
  trap release_lock EXIT
  log_line "stack $JOB-$N start load=$(uptime | sed 's/.*load averages/load/')"
  run_shard "$ROOT" ci-stack "$JOB" "$N"
  log_line "stack $JOB-$N done load=$(uptime | sed 's/.*load averages/load/')"
  release_lock
  trap - EXIT
}

anchor_shard() {
  local JOB=$1 N=$2
  acquire_lock "ci-replica anchor $JOB-$N"
  trap release_lock EXIT
  log_line "anchor $JOB-$N start load=$(uptime | sed 's/.*load averages/load/')"
  run_shard "$BASE_TREE" ci-anchor "$JOB" "$N"
  log_line "anchor $JOB-$N done load=$(uptime | sed 's/.*load averages/load/')"
  release_lock
  trap - EXIT
}

yield_hold() {
  local GAP=${CI_YIELD:-90}
  echo "yielding lock for ${GAP}s"
  sleep "$GAP"
}

base_shard() {
  local JOB=$1 N=$2
  acquire_lock "ci-replica base $JOB-$N"
  trap release_lock EXIT
  log_line "base $JOB-$N start load=$(uptime | sed 's/.*load averages/load/')"
  run_shard "$BASE_TREE" ci-base "$JOB" "$N"
  log_line "base $JOB-$N done load=$(uptime | sed 's/.*load averages/load/')"
  release_lock
  trap - EXIT
}

aot_build_timed() {
  local KIND=$1
  local LOG=/tmp/jest-perf/logs/ci-aot-build-$KIND.log
  rm -rf "$ROOT/node_modules/.cache/jest-aot"
  local start=$(perl -MTime::HiRes=time -e 'print time')
  if [[ "$KIND" == view ]]; then
    (cd "$ROOT" && env TEST_OS=ios node scripts/jest-perf/aot/build.mjs view) >"$LOG" 2>&1
  else
    (cd "$ROOT" && node scripts/jest-perf/aot/build.mjs unit) >"$LOG" 2>&1
  fi
  local end=$(perl -MTime::HiRes=time -e 'print time')
  local wallSec=$(awk -v s="$start" -v e="$end" 'BEGIN { printf "%.2f", e - s }')
  local SHARD=unit
  [[ "$KIND" == view ]] && SHARD=cv
  node "$ROOT/scripts/jest-perf/ledger.mjs" append \
    --exp "ci-aot-$KIND-build" --combo ci-stack --shard "$SHARD" --mode aot-build --run 1 \
    --wallSec "$wallSec" --peakRssMB 0 --status 0 \
    --resultJson "" --commit "$(git -C "$ROOT" rev-parse HEAD)" --gateNa 1
  log_line "aot build $KIND cold wall=${wallSec}s"
}

extras() {
  acquire_lock "ci-replica extras"
  trap release_lock EXIT
  aot_build_timed unit
  aot_build_timed view
  rm -rf "$ROOT/node_modules/.cache/jest-aot"
  (cd "$ROOT" && node scripts/jest-perf/aot/build.mjs unit) >/tmp/jest-perf/logs/ci-aot-build-final-unit.log 2>&1
  (cd "$ROOT" && env TEST_OS=ios node scripts/jest-perf/aot/build.mjs view) >/tmp/jest-perf/logs/ci-aot-build-final-view.log 2>&1
  log_line "final aot mirror built (unit+view)"

  local SIDE_COV=$COVDIR/ci-stack-side.json
  local SIDE_LOG=/tmp/jest-perf/logs/ci-side-cold.log
  local SIDE_CACHE=/tmp/jest-perf/ci-side-cache
  rm -rf "$SIDE_CACHE" /tmp/jest-perf/coverage/ci-side
  mkdir -p /tmp/jest-perf/coverage/ci-side "$COVDIR"
  rm -f "$SIDE_COV"
  local CMD=(yarn jest --config jest.config.js "$X9_SIDE_TEST" --coverage --coverageReporters=json --coverageDirectory=/tmp/jest-perf/coverage/ci-side --cacheDirectory="$SIDE_CACHE" --maxWorkers=8 --silent --forceExit)
  echo "=== ci side step cold: ${CMD[*]}" | tee "$SIDE_LOG"
  local start=$(perl -MTime::HiRes=time -e 'print time')
  set +e
  (cd "$ROOT" && env -u JEST_SKIP_UNTESTED_FILES NODE_OPTIONS=--max-old-space-size=12288 "${CMD[@]}") >>"$SIDE_LOG" 2>&1
  local status=$?
  set -e
  local end=$(perl -MTime::HiRes=time -e 'print time')
  local wallSec=$(awk -v s="$start" -v e="$end" 'BEGIN { printf "%.2f", e - s }')
  [[ -f /tmp/jest-perf/coverage/ci-side/coverage-final.json ]] || { echo "side coverage-final missing" >&2; exit 2; }
  cp /tmp/jest-perf/coverage/ci-side/coverage-final.json "$SIDE_COV"
  node "$ROOT/scripts/jest-perf/coverageTotals.mjs" "$SIDE_COV" >"$COVDIR/ci-stack-side.totals.json"
  rm -rf "$SIDE_CACHE"
  node "$ROOT/scripts/jest-perf/ledger.mjs" append \
    --exp ci-stack-side --combo ci-stack --shard unit --mode side-cold --run 1 \
    --wallSec "$wallSec" --peakRssMB 0 --status "$status" \
    --resultJson "" --commit "$(git -C "$ROOT" rev-parse HEAD)" --gateNa 1
  log_line "side step cold wall=${wallSec}s status=$status"
  release_lock
  trap - EXIT
}

merge() {
  local TREE_NAME=$1 JOB=$2
  local TREE EXP
  if [[ "$TREE_NAME" == base ]]; then TREE=$BASE_TREE; EXP=ci-base; else TREE=$ROOT; EXP=ci-stack; fi
  acquire_lock "ci-replica merge $EXP $JOB"
  trap release_lock EXIT
  local N
  rm -f "$TREE/tests/coverage/"*.json
  if [[ "$JOB" == unit ]]; then
    for N in 1 2 3 4 5 6 7 8 9 10; do
      if [[ "$TREE_NAME" == stack ]]; then
        node "$ROOT/scripts/jest-perf/merge-untested.mjs" \
          "$COVDIR/$EXP-unit-$N.json" "$COVDIR/ci-stack-side.json" \
          "$TREE/tests/coverage/coverage-unit-$N.json"
      else
        cp "$COVDIR/$EXP-unit-$N.json" "$TREE/tests/coverage/coverage-unit-$N.json"
      fi
    done
  else
    for N in 1 2 3 4 5 6; do
      cp "$COVDIR/$EXP-cv-$N.json" "$TREE/tests/coverage/coverage-cv-$N.json"
    done
  fi
  rm -rf "$TREE/tests/merged-coverage"
  local LOG=/tmp/jest-perf/logs/ci-merge-$EXP-$JOB.log
  local start=$(perl -MTime::HiRes=time -e 'print time')
  set +e
  (cd "$TREE" && yarn test:merge-coverage) >"$LOG" 2>&1
  local status=$?
  set -e
  local end=$(perl -MTime::HiRes=time -e 'print time')
  local wallSec=$(awk -v s="$start" -v e="$end" 'BEGIN { printf "%.2f", e - s }')
  [[ -f "$TREE/tests/merged-coverage/coverage-final.json" ]] || { echo "merged coverage-final missing; see $LOG" >&2; exit 2; }
  cp "$TREE/tests/merged-coverage/coverage-final.json" "$COVDIR/$EXP-$JOB-merged.json"
  node "$ROOT/scripts/jest-perf/coverageTotals.mjs" "$COVDIR/$EXP-$JOB-merged.json" >"$COVDIR/$EXP-$JOB-merged.totals.json"
  node "$ROOT/scripts/jest-perf/ledger.mjs" append \
    --exp "$EXP-merge" --combo "$EXP" --shard "$JOB" --mode merge --run 1 \
    --wallSec "$wallSec" --peakRssMB 0 --status "$status" \
    --resultJson "" --commit "$(git -C "$TREE" rev-parse HEAD)" --gateNa 1
  log_line "merge $EXP $JOB wall=${wallSec}s status=$status"
  release_lock
  trap - EXIT
}

case "${1:-}" in
  extras) extras ;;
  pair) pair "$2" "$3" ;;
  merge) merge "$2" "$3" ;;
  run-unit)
    for N in $(seq "$2" "$3"); do pair unit "$N"; yield_hold; done
    ;;
  run-cv)
    for N in $(seq "$2" "$3"); do pair cv "$N"; yield_hold; done
    ;;
  run-base-unit)
    for N in $(seq "$2" "$3"); do base_shard unit "$N"; [[ "$N" != "$3" ]] && yield_hold; done
    ;;
  run-base-cv)
    for N in $(seq "$2" "$3"); do base_shard cv "$N"; [[ "$N" != "$3" ]] && yield_hold; done
    ;;
  run-stack-unit)
    for N in $(seq "$2" "$3"); do stack_shard unit "$N"; [[ "$N" != "$3" ]] && yield_hold; done
    ;;
  run-stack-cv)
    for N in $(seq "$2" "$3"); do stack_shard cv "$N"; [[ "$N" != "$3" ]] && yield_hold; done
    ;;
  anchors)
    anchor_shard unit 1
    yield_hold
    anchor_shard cv 6
    ;;
  cleanup)
    rm -rf /tmp/jest-perf/ci-ci-base-unit-*-cache /tmp/jest-perf/ci-ci-stack-unit-*-cache \
      /tmp/jest-perf/ci-ci-base-cv-*-cache /tmp/jest-perf/ci-ci-stack-cv-*-cache /tmp/jest-perf/ci-side-cache
    log_line "caches cleaned"
    ;;
  *) echo "usage: ci-replica.sh <extras|pair|merge|run-unit|run-cv|run-base-unit|run-base-cv|cleanup> [args]" >&2; exit 2 ;;
esac
