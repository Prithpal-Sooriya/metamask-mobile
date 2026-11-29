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
