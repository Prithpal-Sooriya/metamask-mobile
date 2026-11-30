#!/usr/bin/env bash
# Triage failing files: run each on base / x8 / x2 / stack, --runInBand, report pass/fail + first error line.
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
BASE=/Users/prithpalsooriya/.paseo/worktrees/0fjavq8f/jest-p0
X8=/Users/prithpalsooriya/.paseo/worktrees/0fjavq8f/jest-x8
X2=/Users/prithpalsooriya/.paseo/worktrees/0fjavq8f/jest-x2
OUT=/tmp/jest-perf/triage.tsv

run_one() {
  local TREE=$1 KIND=$2 FILE=$3
  local LOG=/tmp/jest-perf/logs/triage-$(basename "$TREE")-$(basename "$FILE" | tr '/.' '__').log
  local CMD
  if [[ "$KIND" == unit ]]; then
    CMD=(yarn jest "$FILE" --runInBand --silent --forceExit --cacheDirectory=/tmp/jest-perf/triage-cache-$(basename "$TREE"))
  else
    CMD=(yarn jest -c jest.config.view.js "$FILE" --runInBand --silent --forceExit --cacheDirectory=/tmp/jest-perf/triage-cache-$(basename "$TREE"))
  fi
  local start=$(date +%s)
  (cd "$TREE" && env $([[ "$KIND" == cv ]] && echo TEST_OS=ios) NODE_OPTIONS=--max-old-space-size=12288 "${CMD[@]}") >"$LOG" 2>&1
  local status=$?
  local dur=$(( $(date +%s) - start ))
  local err
  err=$(grep -m1 -E '●|TypeError|Error:|Cannot find' "$LOG" | head -c 120 || true)
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$FILE" "$KIND" "$(basename "$TREE")" "$status" "${dur}s" "$err" >>"$OUT"
}

FILES_UNIT=(
  app/components/UI/Predict/views/PredictMarketDetails/PredictMarketDetails.test.tsx
  app/components/Nav/App/App.test.tsx
  app/components/UI/QRHardware/AnimatedQRScanner.test.tsx
  app/core/AppStateEventListener.test.ts
  app/components/Views/confirmations/components/info/custom-amount-info/custom-amount-info.test.tsx
  app/selectors/featureFlagController/card/index.test.ts
  app/core/Multichain/test/utils.test.ts
  app/components/UI/Perps/Views/PerpsOrderView/PerpsOrderView.test.tsx
  app/components/UI/Rewards/utils/formatUtils.test.ts
  app/core/SDKConnect/handlers/handleDeeplink.test.ts
  app/core/WalletConnect/WalletConnectV2.test.ts
  app/components/Views/TrendingView/components/CardList.test.tsx
  app/core/pinTslibHelpers.test.ts
  app/components/UI/Perps/hooks/usePerpsOrderFees.test.ts
  app/components/Views/confirmations/components/token-conversion-asset-header/token-conversion-asset-header.test.tsx
  app/util/support/betaSupportUrl.test.ts
  app/components/UI/Perps/components/PerpsMarketSortDropdowns/PerpsMarketSortDropdowns.test.tsx
  app/core/BackgroundBridge/BackgroundBridge.test.js
  app/components/UI/Money/hooks/useMoneyMicrodeposits.test.ts
  app/components/Views/confirmations/hooks/useConfirmActions.test.ts
  app/core/Engine/controllers/snaps/snap-controller-init.test.ts
  app/core/installTslibHelpers.test.ts
  app/store/sagas/xmlHttpRequestOverride.test.ts
)
FILES_CV=(
  app/components/UI/Assets/watchlist/Views/WatchlistFullScreenView/WatchlistFullScreenView.view.test.tsx
  app/components/Views/Homepage/Sections/Watchlist/WatchlistSection.view.test.tsx
  app/components/UI/TokenDetails/Views/TokenDetailsV1.view.test.tsx
)

: >"$OUT"
for TREE in "$ROOT" "$BASE" "$X8" "$X2"; do
  for F in "${FILES_UNIT[@]}"; do run_one "$TREE" unit "$F"; done
  for F in "${FILES_CV[@]}"; do run_one "$TREE" cv "$F"; done
done
echo "triage complete: $OUT"
column -t -s$'\t' "$OUT"
