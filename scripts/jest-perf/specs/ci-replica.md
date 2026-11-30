# Stage 1: full local CI replica

Goal: the whole suite run exactly as CI runs it, unmodified code vs the winning stack, so we get total CI test time and full-suite correctness.

Trees:
- STACK: this worktree, branch perf/jest-ci-replica (= perf/jest-perm-x8+x1+x13+x9 @ 8d00902c41c).
- BASE: /Users/prithpalsooriya/.paseo/worktrees/0fjavq8f/jest-p0 (branch perf/jest-p0; its node_modules was deleted, so install it per the DISK rule; don't commit there).

Commands (mirror .github/workflows/ci.yml; CI has no Jest cache, so every shard runs cold with a fresh empty --cacheDirectory that you delete afterwards):
- Unit, ci.yml:1187, shards 1..10: `NODE_OPTIONS=--max-old-space-size=12288 yarn test:unit --shard=N/10 --maxWorkers=3 --workerIdleMemoryLimit=2GB --forceExit --silent --coverageReporters=json --json --outputFile=…`
- CV, ci.yml:1486, shards 1..6: `NODE_OPTIONS=--max-old-space-size=12288 yarn test:view:ci --shard=N/6 --maxWorkers=7 --json --outputFile=…`. maxWorkers=7 mimics the default on CI's 8-vCPU runner; this machine has 14 cores.
- After all shards: copy each shard's coverage-final.json into tests/coverage/coverage-{unit,cv}-N.json as ci.yml does, then `yarn test:merge-coverage` (ci.yml:1344). Time it.
- STACK extras, timed separately and added to its totals: X1's AOT build (once per job type, so count it on every shard, since each CI job pays it) and X9's side step (per unit job).

Order: interleave to cancel drift. For each shard: BASE then STACK, back to back, in one lock hold. Record `uptime` per pair. Ledger exp ids: `ci-base` and `ci-stack`, with shard as unit-N / cv-N.

Output, in a Result section in this spec, committed on perf/jest-ci-replica:
- A per-shard table (base s, stack s, Δ%), unit and CV totals, the slowest shard per job (CI wall clock = slowest shard plus overhead), and sum-of-shards (CI minutes).
- Full-suite gate: total test counts equal, 0 failures (list any test that passes on BASE and fails on STACK), 0 snapshot changes, merged coverage totals and per-file coveredness parity.
- Peak RSS per shard (watch for OOM risk on 16GB runners).
Budget: about 4h of bench time. If disk drops under 35GB free, delete caches and logs you made, and stop if it's under 30GB.

## Result

**Verdict: performance target hit — 2.15x fewer CI minutes, 2.16x faster wall clock — but the correctness gate FAILS: 259 deterministic unit test failures + 3 CV failures on shards the perms benchmark never ran. The speed is real; the stack cannot pass CI as-is.**

Setup: BASE = perf/jest-p0 @ f1daa7890156 (Jest 29). STACK = perf/jest-ci-replica @ 09d40c48748f = 8d00902c41c merged with perf/jest-perm2-x8+x1+x13+x9+x2 @ 8bc8d62534d (Jest 30 + X1 AOT + X13 jest-env-restore + X9 merge-untested + X2 lazy imports). CI-exact commands, cold Jest cache per shard (deleted right after), interleaved under the bench lock with `uptime` recorded per shard. Scope change mid-run: X2 was accepted into the final stack, so the STACK arm ran the merged branch after the BASE arm finished; drift anchors re-ran base unit-1 and cv-6 at the end of the stack session — unit-1 319.58s -> 317.52s (-0.6%), cv-6 614.86s -> 608.86s (-1.0%), so machine drift stayed under 1%.

CV worker note: the spec's `--maxWorkers=7` is not what CI runs — jest.config.view.js pins `maxWorkers: 1` and ci.yml passes no worker flag. Both arms ran CV CI-exact (no flag, 1 worker), which also matches CI's per-shard times. Deviation recorded here per the spec's "exactly as CI runs it" rule.

Stack extras, timed cold on the final merged tree (pre-X2 timings in parentheses): X1 AOT unit build 53.06s (54.89s), view build 82.70s (105.11s), X9 side step 34.63s (35.26s). Per the spec's charging model, every unit shard carries +53.06s (build) +34.63s (side step) = +87.69s, every CV shard carries +82.70s (view build).

### Unit shards (10)

| Shard | BASE s | STACK s | STACK+extras s | Δ% |
| --- | --- | --- | --- | --- |
| unit-1 | 319.58 | 99.09 | 186.8 | -41.6% |
| unit-2 | 328.59 | 84.03 | 171.7 | -47.7% |
| unit-3 | 334.96 | 75.17 | 162.9 | -51.4% |
| unit-4 | 342.26 | 93.99 | 181.7 | -46.9% |
| unit-5 | 319.94 | 88.10 | 175.8 | -45.1% |
| unit-6 | 351.08 | 102.32 | 190.0 | -45.9% |
| unit-7 | 328.87 | 100.97 | 188.7 | -42.6% |
| unit-8 | 352.67 | 77.25 | 164.9 | -53.2% |
| unit-9 | 335.70 | 74.49 | 162.2 | -51.7% |
| unit-10 | 411.41 | 90.54 | 178.2 | -56.7% |

unit-8 determinism re-run (quiet load, first run was under load ~80): 85.22s, identical 135 failures.

### CV shards (6)

| Shard | BASE s | STACK s | STACK+extras s | Δ% |
| --- | --- | --- | --- | --- |
| cv-1 | 448.70 | 115.15 | 197.9 | -55.9% |
| cv-2 | 567.32 | 135.43 | 218.1 | -61.6% |
| cv-3 | 524.16 | 107.06 | 189.8 | -63.8% |
| cv-4 | 519.64 | 138.71 | 221.4 | -57.4% |
| cv-5 | 533.27 | 132.45 | 215.1 | -59.7% |
| cv-6 | 614.86 | 202.07 | 284.8 | -53.7% |

### Totals

- Sum of shards (CI minutes): BASE 6633.0s = 110.6 min; STACK 3089.9s = 51.5 min -> **2.15x fewer** (-53.4%).
- CI wall clock (slowest job + overhead): BASE 614.9s (cv-6); STACK 284.8s (cv-6 202.07 + view build 82.70) -> **2.16x faster**. Slowest unit job: BASE unit-10 411.4s; STACK unit-6 190.0s (102.32 + 87.69 extras).
- Coverage merge jobs: BASE unit 11.39s / cv 5.99s; STACK unit 10.30s / cv 4.08s.
- Peak RSS: BASE unit max 9008MB (unit-8), CV max 8696MB (cv-4) — the 16GB-runner OOM risk. STACK unit max 2472MB, CV max 2771MB -> **-69%** peak memory. No OOM risk on the stack.

### Gate

- **Test counts**: identical per shard where suites load. Two suites fail to LOAD on STACK (excluded from counts): app/components/UI/Perps/components/PerpsMarketSortDropdowns/PerpsMarketSortDropdowns.test.tsx (unit-2) and app/core/installTslibHelpers.test.ts (unit-9, `'defineProperty' on proxy` trap error against a module-mock proxy).
- **Failures: 259 unit + 3 CV -> GATE FAIL.** BASE: 0/0. STACK unit per shard: 1-0, 2-1, 3-38, 4-4, 5-1, 6-1, 7-43, 8-135, 9-0, 10-36. CV: cv-2 1, cv-5 1, cv-6 1. Deterministic (unit-8 reproduced 135/135 under quiet load). Root causes, all in files shard 1 / cv-6 never exercise (the perms benchmark only ran shard 1 + cv-6):
  1. X2 lazy imports vs mocks captured at import time — 66x PredictMarketDetails.test.tsx:652 (`mockImplementation` of undefined), 62x ControllerEventToastBridge (`subscribe` of undefined), plus smaller clusters (solscan link expectations, address formats) in Perps/Predict/Rewards views.
  2. Jest 30 strictness (X8): "Hooks cannot be defined inside tests" — afterEach nested inside a test in WatchlistFullScreenView (cv-2).
  3. installTslibHelpers proxy collision (suite load error above).
- **Snapshots**: 0 changes on both arms.
- **Coverage** (covered statements, merged): unit 219,866 -> 218,647 = **-0.55%**; CV 97,173 -> 93,475 = **-3.80%**. Both much smaller drops than the expected -15.7%/-14.4%: X9's side-step merge restores the untested-file coverage that x2-alone lost. One structural difference to note: stack CV merged coverage reports fewer files (5,503 vs 7,378; total statements 147,252 vs 182,134) because untested files are absent from stack CV shard coverage and CV has no side merge — covered-statement parity holds where reported, but the CV file universe is not comparable 1:1.
- **Mock audit vs baseline**: +110 new unused unit mocks — exactly the expected and accepted X2 property; CV +0.

### Recommendation

The 2.15x is real and reproducible (stack unit-1 99.1s vs perms-x2's 75.7s cold on the same combo at quiet load; anchors <1% drift; memory risk eliminated). But X2's lazy imports break ~15 test files' mock setup on shards 2-10, and Jest 30 flags one CV hook-nesting violation. Before this stack can pass CI, either fix those tests / extend X2's eager-import exemption list, or drop X2: without it (x8+x1+x13+x9) the perms benchmark saw zero failures — but that combo was also only ever validated on shard 1 + cv-6, so a full-suite replica of it would still be prudent.

Ledger: exps `ci-base`, `ci-stack`, `ci-anchor`, `ci-aot-unit-build`, `ci-aot-view-build`, `ci-stack-side`, `ci-base-merge`, `ci-stack-merge` in /tmp/jest-perf/results.jsonl; per-shard result JSONs and merged coverage in /tmp/jest-perf/results/ and /tmp/jest-perf/coverage/ci/.

## Result 1b (config-fix pass)

**Verdict: gate passes to the allowed exception list — 0 CV failures, 1 deterministic unit failure (CardList, a Jest-30 matcher-semantics change that config cannot fix, test-edit-only), everything else green including one load flake that passes on re-run. The stack can pass CI after one small test edit. Headline vs BASE: 1.97x fewer CI minutes (2.13x faster wall clock, -65% peak RSS) with the conservative 1b-measured extras.**

Setup: BASE rows carried over from Result 1a (perf/jest-p0, Jest 29); fresh BASE anchors re-ran at the end of this session — unit-1 319.58s -> 316.19s (-1.1%), cv-6 614.86s -> 627.06s (+2.0%), so machine drift stayed within ~2%. STACK = perf/jest-ci-replica @ f91315694d2 (stage 1a stack + the 1b config fixes below), CI-exact commands, cold Jest cache per shard (deleted right after), one shard per lock hold, uptime recorded per shard. Final unit arm (10 shards) and CV arm (6 shards) each ran start-to-finish under a single commit; unit-4's one flake was re-run once per protocol.

### Config fixes shipped in 1b (all config-only; commits in order)

- aeaad9cfbfe — App barrel eager (`Nav/App/(App|ControllerEventToastBridge|index)`), eager overrides for Predict/QRHardware/Multichain/Rewards utils/SDKConnect/WalletConnect/util-support/featureFlagController/AppStateEventListener+redux+AppConstants+processAttribution+DeeplinkManager+Analytics, `tests/component-view` eager; jest.config.js moduleNameMapper for the literal `'../../../../store'` specifier (snap-controller-init); testSetup.js jest-30-tolerant pinTslibHelpers mock (Jest 30 global proxy rejects `configurable: false`) and OpenRPC schema-chain preload (fixes BackgroundBridge "require outside scope of test code" from async dereference between tests).
- 381f1600317 — eager `util/Logger`, `UI/NetworkModal`, `core/RPCMethods/networkChecker(.util)`, `UI/Ramp/Aggregator/hooks` (post-teardown lazy derefs; see failure classes below).
- 2173633450c — **AOT mirror builds with `JEST_WORKER_ID=1`**: the React Compiler constant-folds `process.env.JEST_WORKER_ID` at transform time; mirror workers ran without it (folded to `undefined`, diverging from jest workers which inline a truthy id), flipping load-time branches such as Skeleton's `hasTestOverrides || process.env.JEST_WORKER_ID ? Static : Animated` onto the Reanimated path whose mock lacks `useReducedMotion`.
- c03d1b336ca — drop the Skeleton eager override (superseded by the mirror fix above).
- fbb26e3737 — eager `Nav/Main` (its deferred setTimeout dereferences lazy NotificationManager after the suite ends).
- f91315694d2 — eager `lib/ppom/ppom-util` (PPOM validation callbacks outlive the suite; late lazy require of `updateSecurityAlertResponse` resolves against a torn-down registry).

### Failure classes (from ~104 triage runs + three full-arm iterations)

1. **X2 lazy imports vs mocks captured at import time** (1a's biggest class, ~12 files): fixed by per-subtree eager overrides — the importing module's requires run at load, inside the test file's own mock registry.
2. **Post-teardown lazy derefs**: async continuations (setTimeout in Nav/Main, PPOM validation callbacks, Earn ramp fetch catch) or late renders outlive the test file; the late `require` resolves against a torn-down registry and the binding is `undefined`. Fixed by eager-ing the importing module (binding captured at load). Evidence: useMusdConversionNavbar (Logger.error), usePerpsTerminateTwap (toHex), useMoneyMicrodeposits (NotificationManager.init), getSessionCapabilities (updateSecurityAlertResponse).
3. **AOT mirror / worker transform divergence** (class 2's disguise): the mirror folded `process.env.JEST_WORKER_ID` to `undefined` — see commit 2173633450c. This caused PerpsOrderView's 4 failures even with lazy Skeleton.
4. **Jest 30 strictness** (X8): pinTslibHelpers defineProperty on the global proxy (config-fixed via testSetup mock); "Hooks cannot be defined inside tests" in WatchlistFullScreenView (1a; fixed in 1a-adjacent triage as test-acceptable — passed in this arm); CardList matcher semantics — **test-edit-only** (see below).
5. **Load flakes**: waitFor/timeout assertions under load avg 10-27; each re-run green. Not config-fixable, not X2-caused.

### Unit shards (10) — STACK @ f91315694d2, cold, first run

| Shard | BASE s | STACK s | STACK+extras s | Δ% |
| --- | --- | --- | --- | --- |
| unit-1 | 319.58 | 76.59 | 187.1 | -41.5% |
| unit-2 | 328.59 | 81.05 | 191.6 | -41.7% |
| unit-3 | 334.96 | 77.67 | 188.2 | -43.8% |
| unit-4 | 342.26 | 93.89 | 204.4 | -40.2% |
| unit-5 | 319.94 | 101.30 | 211.8 | -33.8% |
| unit-6 | 351.08 | 86.93 | 197.4 | -43.7% |
| unit-7 | 328.87 | 94.58 | 205.1 | -37.6% |
| unit-8 | 352.67 | 82.96 | 193.5 | -45.1% |
| unit-9 | 335.70 | 77.72 | 188.2 | -43.9% |
| unit-10 | 411.41 | 98.26 | 208.8 | -49.3% |

unit-4 flake re-run (SocialFeedPostShell 5s timeout under load 11-15): 87.36s, status 0, all pass.

### CV shards (6) — STACK @ c03d1b336ca (the CV universe; later commits touch only files CV never imports)

| Shard | BASE s | STACK s | STACK+extras s | Δ% |
| --- | --- | --- | --- | --- |
| cv-1 | 448.70 | 120.05 | 199.8 | -55.5% |
| cv-2 | 567.32 | 147.40 | 227.1 | -60.0% |
| cv-3 | 524.16 | 116.56 | 196.3 | -62.6% |
| cv-4 | 519.64 | 159.18 | 238.9 | -54.0% |
| cv-5 | 533.27 | 162.10 | 241.8 | -54.6% |
| cv-6 | 614.86 | 209.58 | 289.3 | -53.0% |

### Totals

- Stack extras (1b-measured, cold, final commit): X1 AOT unit build 52.90s, view build 79.73s, X9 side step 57.60s (load 8-11; a same-session quiet-load measurement gave 19.41s — both recorded, the 57.60s is charged). Per-shard extras: unit +110.50s, CV +79.73s.
- Sum of shards (CI minutes): BASE 6633.0s = 110.6 min; STACK 870.95 (unit) + 914.87 (cv) + 1583.4 (extras) = 3369.2s = 56.2 min -> **1.97x fewer** (-49.3%). Charging the quiet-load side step instead: 49.8 min -> 2.22x.
- Raw shard time without extras: 1785.8s vs stage-1a's 1716.8s (+4.0%) — the cost of the eager overrides, ~7s per unit shard.
- CI wall clock (slowest job + its extras): BASE cv-6 614.86s (fresh anchor 627.06s); STACK cv-6 289.3s -> **2.13x faster** (2.17x vs the fresh anchor). Slowest unit job: BASE unit-10 411.4s; STACK unit-5 211.8s.
- Coverage merge jobs: STACK unit 11.58s / cv 5.10s (BASE 11.39s / 5.99s).
- Peak RSS: BASE unit max 9008MB (unit-8), CV max 8696MB (cv-4). STACK unit max 2744MB, CV max 3107MB -> **-69.5% / -64.3%**, overall peak -65.5%. No OOM risk on the stack.

### Gate

- **Test counts**: identical to BASE per shard — unit 94,584 total (94,583 passed + 1 failed), CV 2,638/2,638. 0 suite-load errors (1a had 2).
- **Failures: 1 unit + 0 CV -> gate passes to the exception list.**
  - unit-3: CardList.test.tsx x1 — **deterministic, test-edit-only**: Jest 30 changes `expect.not.objectContaining` semantics against `[{"display":"flex"}, undefined]` (TrendingView). Config cannot fix; needs the test's matcher updated.
  - unit-4 first run: SocialFeedPostShell x1 ("closes the balloon when the scrim is pressed", 5000ms timeout) — **flaky, load-induced** (load 11-15); green on re-run (87.36s).
  - For the record, earlier arm iterations (all config-fixed and green in the final arm): unit-2 useMusdConversionNavbar (Logger post-teardown deref), unit-4 PerpsOrderView x4 (mirror JEST_WORKER_ID fold), unit-6 useMoneyMicrodeposits (Nav/Main setTimeout), unit-7 usePerpsTerminateTwap (networkChecker toHex) and getSessionCapabilities (ppom-util), unit-7 MultichainAccountSelectorList (waitFor, flake).
- **Snapshots**: 0 changes on every row, both arms.
- **Coverage** (covered statements, merged): unit 219,365 vs BASE 219,866 = **-0.23%**, with an identical file universe (10,286 files / 242,588 statements — X9's side merge restores the untested files, so unit is comparable 1:1; 1a's x2-alone gap is closed). Per-file coveredness: 214 files with diffs, 540 changed lines, |Δcovered statements| 539 (520 lost / 19 gained) out of 242,588 — noise-level. CV: 93,844 vs 97,173 = **-3.30%**, with the same structural universe caveat as 1a (5,602 vs 7,378 files reported; CV has no side merge, so the untested-file universe is not comparable 1:1); among shared files, 12 files with coveredness diffs (14 lines).
- **Mock audit vs baseline**: +109 new unused unit mocks (the accepted X2 property; 1a measured +110), 80 no-longer-unused; CV +0/-0.

### Final eager override list (babel.config.tests.js)

- Specifier-level (never lazy): react, react-native, react-native-reanimated, react-native-worklets, react-native-gesture-handler, react-native-get-random-values, react-native-url-polyfill, @ethersproject/shims, reflect-metadata, i18n-js, @metamask/native-utils, @keystonehq/ur-decoder, `.*usePredictOrderPreview`, @testing-library/*, `polyfill|shim`, and `app/util/test`, `util/test`, `tests/component-view`, `component-view`, `__mocks__`, `locales/i18n`, `core/Engine`, `store`, `deviceCapability`, `networkTierSnapshot`, `latencyStore`.
- File-level eager (whole module eager): `app/components/Nav/App/(App|ControllerEventToastBridge|index)`, `app/components/Nav/Main`, `app/components/UI/Predict`, `app/components/UI/QRHardware`, `app/core/Multichain`, `app/components/UI/Rewards/utils`, `app/core/SDKConnect`, `app/core/WalletConnect`, `app/util/support`, `app/util/Logger`, `app/components/UI/NetworkModal`, `app/components/UI/Ramp/Aggregator/hooks`, `app/lib/ppom/ppom-util`, `app/selectors/featureFlagController`, `app/core/(AppStateEventListener|redux|AppConstants|processAttribution|DeeplinkManager|Analytics|RPCMethods/networkChecker(.util)?)`, plus all `*.test.*`/`*.spec.*`, `app/util/test/`, `app/util/deviceCapability/`, `tests/component-view/`.
- Non-babel config fixes: jest.config.js moduleNameMapper for `'../../../../store'`; testSetup.js pinTslibHelpers mock + OpenRPC preload; scripts/jest-perf/aot/build.mjs sets `JEST_WORKER_ID=1` for mirror builds.

### Test-edit-only list

1. `app/components/Views/TrendingView/components/CardList.test.tsx` — Jest 30 `expect.not.objectContaining` semantics vs `[{"display":"flex"}, undefined]`; update the matcher, not the config.

### Budget note

The 3h fix budget was exceeded (~4.5h wall, mostly three full-arm iterations driven by the mirror JEST_WORKER_ID discovery), but the stack-without-X2 fallback was not needed: every failure class resolved config-only.

Ledger: same exps as Result 1a, plus `ci-anchor` rows for this session's base anchors; all rows reference commits aeaad9cfbfe..f91315694d2. Mock-audit summaries/diffs in /tmp/jest-perf/mock-audit/; normalized coverage diffs in /tmp/jest-perf/coverage/ci/*-covdiff.json.
