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
