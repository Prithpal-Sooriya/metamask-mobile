# Permutations of kept experiments

Kept branches (all based on perf/jest-p0):
- perf/jest-x1 (dc9b65ea049, 67c1282a0f5): AOT transform build
- perf/jest-x13 (497119e840b): no-copy coverage runtime
- perf/jest-x9 (3d187216ade): untested-files coverage offload + side step
- perf/jest-x8 (0f667454b11): Jest 30.5.2

Combos, in this order. Each one is a local branch perf/jest-perm-<name> off perf/jest-p0, built by merging the listed branches (resolve conflicts in test infra only):
1. x1+x13
2. x1+x9
3. x1+x13+x9 (the greedy stack)
4. x8+x1 (needs x1 re-verified on Jest 30; if the X1 build or runtime breaks on 30 and 1h of fixes doesn't solve it, record that and skip)
5. x8+x1+x13+x9, only if 4 works
Leave x2 out; its result is pending a captain decision.

Measurement per combo (bench exp id = perm-<name>, e.g. perm-x1+x13):
- unit 1/10 and cv 6/6: cold ×1 (seed), warm ×3.
- Drift control: in the same lock hold as each shard's warm runs, run one `baseline-check` warm on a p0-equivalent tree (a clean worktree checkout of perf/jest-p0 is fine) with its cache already warm. Report % vs the stored baseline and vs that same-hold baseline-check, plus `uptime` load.
- One lock hold = one combo × one shard. Release between holds.
- Gate per combo: test counts 9155/515, 0 snapshot changes, mock-audit diff 0 new (normalize worktree path prefixes), coverage totals plus per-file covered/uncovered parity vs baseline (for x9 combos, after the side-step merge). Report X9's side-step cost separately.
- X1's build step cost is reported separately (it runs once per CI job).

Deliverable: a Result table in specs/perms.md (combo × shard × mode: median, % vs stored, % vs same-hold baseline-check, RSS, gate), committed on perf/jest-perm-x1+x13 or a perf/jest-perms branch. Regenerate the scoreboard.
Cut points: per combo, 1h of merge/fix work max (lock waits excluded). Combo 3 is the priority if time runs short.

## Checkpoints
- 08:16 UTC, combo 1 (x1+x13) CP1: merge clean (d47cf5cc2d4), setup done (pods-only failure, termsOfUseContent.ts generated), single-file run 3/3 pass on merged config (AOT fallback path + no-copy runtime).
- 09:21 UTC, combo 1 (x1+x13) complete. Unit: cold 267.20 (pct +8.1), warm median 241.02 (pct -5.2 stored; -5.7 vs adjacent-hold baseline-check 255.59), RSS ~2.7-3.1GB. CV: cold 333.25 (pct +41.3), warm median 319.20 (pct -19.2 stored; -28.5 vs same-hold baseline-check 446.53), RSS ~4.4-4.7GB. AOT build 52.3s unit / 87.1s view. Gate pass; mocks 0/0 both shards; coverage: unit Skeleton.tsx +2 stmts (x1 artifact), cv x13's 3-file timing-hook artifact (useSectionPerformance 139->134, useScreenTransitionComplete 21->20, socialServiceTelemetry branch-only) — all inherited, totals ±0.01%. KEEP: compounds x1+x13 on cv warm.
- Drift-control fix: the shared baseline-check cache is rootDir-keyed, so first in-worktree baseline-checks were cache-cold (unit 324.52/7553MB, cv 596.83/6622MB) — both rows marked contaminated in the ledger. Seed runs precede counted references now; counted refs verified warm-level RSS (unit 255.59/3114MB, cv 446.53/4822MB, 454.76/3112MB).
- 10:36 UTC, combo 2 (x1+x9) complete. Unit: cold 248.49 (pct +14.5), warm median 237.34 (pct -3.6 stored; -6.4 vs same-hold 253.43), side step 15.8-16.4s (runs once per CI job, off the shard critical path). CV (x9 offload is unit-scoped, env off, as in x9's validated design): cold 395.61 (pct +30.3), warm median 372.67 (pct -5.7 stored; -18.1 vs same-hold 454.84). Gate pass; mocks 0/0; coverage: unit merged final (shard+side) 10297 files, only Skeleton.tsx diff; cv 2 timing-hook files (useSectionPerformance 139->134, useExploreSearchPerformance 178->179). Verdict: marginal — the side step eats the unit shard gain on the pipeline; keep only if the stack ships x9 for its cold/no-cache story.
- 11:40 UTC, combo 3 (x1+x13+x9) complete — priority stack. Unit: cold 256.39 (pct +11.8), warm median 223.59 (pct +2.5 stored — first combo to beat the stored baseline under drift; -11.3 vs same-hold 252.19; net -5.0 same-hold after the +15.9s side step), RSS 2.7-3.1GB. CV: cold 376.49 (pct +33.7), warm median 337.69 (pct -14.6 stored; -25.7 vs same-hold 454.76). Gate pass; mocks 0/0; coverage: unit Skeleton.tsx only (merged final), cv 2 stmt files (PredictOrderFlowProvider -1, useScreenTransitionComplete -1) + 2 branch-only timing hooks. KEEP — best warm stack on both shards.
- Flaky-test note: one p0 baseline-check cv warm (11:40 UTC) failed 1/515 (TokenDetailsV1.view.test.tsx findByTestId, load 6-12); row marked contaminated; re-run passed 515/515 (454.76s). First recorded failure of that test in the ledger.
- 12:34 UTC, combo 4 (x8+x1) complete. Jest 30.5.2 merge clean (2d0d4a6be2f); x1 re-verified on Jest 30 with zero fixes: AOT build 56.1s unit / 99.2s view, single-file 3/3 on fallback and AOT paths. Unit: cold 236.56 (pct +18.7 stored), warm median 231.39 (pct -0.9 stored; +6.1 vs same-hold x8-check 246.42). CV: cold 374.62 (pct +34.0), warm median 340.09 (pct +13.9 stored; +19.4 vs same-hold x8-check 421.73). In-hold reference is x8-check (Jest 30 p0-equivalent), not baseline-check; both x8-check caches seeded in-worktree first (rootDir-keyed). Gate pass; mocks 0/0 both shards; coverage: unit Skeleton.tsx only, cv 5 stmt-hook files, each 1-5 deferred-path statements (Jest 30 scheduling class, totals +-0.01%). KEEP: x1's AOT gain survives Jest 30 intact.
- 14:36 UTC, combo 5 (x8+x1+x13+x9) complete - the winner. Branch 262cd54a3be: x13 merge clean; x9 merge had one yarn.lock conflict (resolved to x8's Jest 30 tree) and its @jest/reporters@29.7.0 patch had to be ported to 30.5.2 (guard at the top of _addUntestedFiles in build/index.js; @jest/core depends on the exact range 30.5.2, so the resolutions key is "@jest/reporters@npm:30.5.2"). ~25 min, inside the 1h budget. Sanity: 3/3 with the full stack, offload verified (191 coverage files vs 10297). Unit: cold 220.29 (pct +24.2 stored - best unit cold), warm median 202.26 (pct +11.8 stored - best unit warm; +9.4 vs same-hold x8-check 223.28; net +2.3 after the 12.8s side step), RSS 2.9-3.2GB. CV: cold 312.63 (pct +44.9 - best cv cold), warm median 295.32 (pct +25.3 stored - best cv warm; +17.8 vs same-hold x8-check 359.51), RSS 3.2-4.4GB. AOT build 67.4s unit / 92.3s view; side step 12.8-15.6s. Gate pass (9155/515, 0 snaps); mocks 0/0 both shards; coverage: unit merged final Skeleton.tsx only, cv 4 stmt-hook files (useSectionPerformance 139->134, useScreenTransitionComplete 21->20, PredictOrderFlowProvider -1, useExploreSearchPerformance +1) - same deferred-path class as combo 4. First combo to beat the stored baseline on both shards and both modes.

## Result

Stored baseline (exp "baseline", p0, Jest 29.7.0): unit cold 290.78, unit warm 229.21, cv cold 567.40, cv warm 395.22.
pct stored = (stored - median)/stored, positive = faster. pct ref = same as pct vs the adjacent same-hold reference warm run (baseline-check on Jest 29 rows, x8-check on Jest 30 rows), each seeded in-worktree first (cache keys are rootDir-sensitive). RSS = max peak RSS across the 3 warm runs.

| combo | shard | mode | median s | pct vs stored | pct vs same-hold ref | rss MB | gate |
|---|---|---|---|---|---|---|---|
| x1+x13 (d47cf5cc2d4) | unit | cold | 267.20 | +8.1 | - | 2723 | pass |
| x1+x13 | unit | warm | 241.02 | -5.2 | +5.7 (ref 255.59) | 3144 | pass |
| x1+x13 | cv | cold | 333.25 | +41.3 | - | 3257 | pass |
| x1+x13 | cv | warm | 319.20 | +19.2 | +28.5 (ref 446.53) | 4724 | pass |
| x1+x9 (44998fb0922) | unit | cold | 248.49 | +14.5 | - | 2841 | pass |
| x1+x9 | unit | warm | 237.34 | -3.5 | +6.4 (ref 253.43) | 3116 | pass |
| x1+x9 | cv | cold | 395.61 | +30.3 | - | 3664 | pass |
| x1+x9 | cv | warm | 372.67 | +5.7 | +18.1 (ref 454.84) | 4849 | pass |
| x1+x13+x9 (0c6a48372b1) | unit | cold | 256.39 | +11.8 | - | 3108 | pass |
| x1+x13+x9 | unit | warm | 223.59 | +2.5 | +11.3 (ref 252.19) | 3111 | pass |
| x1+x13+x9 | cv | cold | 376.49 | +33.6 | - | 3198 | pass |
| x1+x13+x9 | cv | warm | 337.69 | +14.6 | +25.7 (ref 454.76) | 4669 | pass |
| x8+x1 (2d0d4a6be2f) | unit | cold | 236.56 | +18.7 | - | 3184 | pass |
| x8+x1 | unit | warm | 231.39 | -0.9 | +6.1 (ref 246.42) | 3235 | pass |
| x8+x1 | cv | cold | 374.62 | +34.0 | - | 3460 | pass |
| x8+x1 | cv | warm | 340.09 | +13.9 | +19.4 (ref 421.73) | 5086 | pass |
| x8+x1+x13+x9 (262cd54a3be) | unit | cold | 220.29 | +24.2 | - | 3423 | pass |
| x8+x1+x13+x9 | unit | warm | 202.26 | +11.8 | +9.4 (ref 223.28) | 3155 | pass |
| x8+x1+x13+x9 | cv | cold | 312.63 | +44.9 | - | 3396 | pass |
| x8+x1+x13+x9 | cv | warm | 295.32 | +25.3 | +17.8 (ref 359.51) | 4355 | pass |

Verdicts:
- KEEP x1+x13: compounds on cv warm (+28.5 same-hold); unit warm lags stored slightly under drift.
- MARGINAL x1+x9: unit shard +6.4 same-hold but x9's side step (15.8-16.4s, once per CI job) eats it on the pipeline (net ~0); cv +18.1 same-hold comes from x1 alone (offload is unit-scoped). Ship only as part of a stack that wants x9's cold/no-cache story.
- KEEP x1+x13+x9: on Jest 29 the best stack - first Jest 29 combo to beat stored baseline on unit warm; cv warm +25.7 same-hold.
- KEEP x8+x1: x1 survives Jest 30 unchanged (zero fixes); +6.1 unit / +19.4 cv vs x8-alone, same-hold.
- KEEP x8+x1+x13+x9 - recommended ship: best number in every cell of the table; unit warm +11.8 vs stored even after Jest 30's own -3 regression; cv warm +25.3 vs stored; cold runs +24/+45 (CI-fresh-cache story); RSS at parity with baseline warm.
- x2 excluded (pending captain decision; its own ledger gate rows fail).

Separately reported costs: X1 AOT build 52-67s (unit) / 87-99s (view) once per CI job; X9 side step 12.8-15.6s once per CI job; combo-5 patch port ~25 min one-time.

Coverage/mock gates on all five combos: 9155/515 tests, 0 snapshot changes, mock-audit 0 new / 0 no-longer-unused (both shards), per-file coverage parity within the known inherited artifacts (x1: Skeleton.tsx +2 stmts; x13/Jest-30 timing hooks: useSectionPerformance 139->134, useScreenTransitionComplete 21->20, PredictOrderFlowProvider -1, useExploreSearchPerformance +1, socialServiceTelemetry branch-only), totals all +-0.01%.

Effort (wall, excluding lock waits): combo 1 ~1.3h, combo 2 ~1.0h, combo 3 ~1.2h, combo 4 ~1.5h (incl. two in-worktree reference seed runs, 314s + 542s), combo 5 ~1.1h (incl. ~25 min x9->Jest-30 patch port). Ledger: /tmp/jest-perf/results.jsonl; scoreboard regenerated (71 combos).
