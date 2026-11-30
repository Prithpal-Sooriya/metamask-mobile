#!/usr/bin/env bash
set -euo pipefail

BENCH_DIR=/tmp/jest-perf
LOCK_DIR=$BENCH_DIR/bench.lock
OWNER_FILE=$BENCH_DIR/bench.owner
LOCK_HELD=0

acquire_lock() {
  local owner="$1"
  mkdir -p "$BENCH_DIR" "$BENCH_DIR/logs" "$BENCH_DIR/results" "$BENCH_DIR/coverage"
  while true; do
    if mkdir "$LOCK_DIR" 2>/dev/null; then
      printf 'owner=%s\npid=%s\nstarted=%s\n' "$owner" "$$" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >"$OWNER_FILE"
      LOCK_HELD=1
      return 0
    fi
    local started age
    started=$(sed -n 's/^started=//p' "$OWNER_FILE" 2>/dev/null || true)
    if [[ -n "${started:-}" ]]; then
      age=$(( $(date -u +%s) - $(date -ju -f '%Y-%m-%dT%H:%M:%SZ' "$started" +%s) ))
      if (( age > 2700 )); then
        echo "bench lock stale (${started}); taking over" >&2
        rm -rf "$LOCK_DIR" "$OWNER_FILE"
        continue
      fi
    fi
    echo "bench lock busy ($(tr '\n' ' ' <"$OWNER_FILE" 2>/dev/null)); retrying in 30s" >&2
    sleep 30
  done
}

release_lock() {
  if [[ "$LOCK_HELD" == 1 ]]; then
    LOCK_HELD=0
    rmdir "$LOCK_DIR" 2>/dev/null || true
    rm -f "$OWNER_FILE" 2>/dev/null || true
  fi
}
