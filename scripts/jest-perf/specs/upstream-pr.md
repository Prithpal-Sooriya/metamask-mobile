# Stage 3: upstream DRAFT PR (MetaMask/metamask-mobile), DO-NOT-MERGE

Phase-1 candidate (fork-validated): the j29 arm at c3e82fde50f on perf/fork-stack-j29.
- Jest 29, no AOT, zero test-file edits.
- Contains: X2 lazy imports with the stage 1b eager overrides, X13 runtime-nocopy, X9 untested-file side step, the testSetup preloads, a moduleNameMapper fix, and a CI-only testTimeout of 10s/30s.
- Fork results:
  - critical path 705s vs base 1070s (−34%);
  - runner minutes 126–137 vs 220 (about −40%);
  - unit test step 231s vs 720s, CV test step 264s vs 715s;
  - green on rerun.

Build branch `perf/jest-speed-phase1` FROM origin/main (fetch first). Bring over only the shipped config changes: babel.config.tests.js, jest.config.js, app/util/test/testSetup.js, package.json/yarn.lock (only what phase 1 needs), and the X13/X9 runtime helpers they import. Don't copy the jest-perf bench tooling, specs, the fork workflow, or the AOT scripts. X9's CI side step:
- do NOT change .github/workflows (CI changes wait for the captain's review);
- put the exact ci.yml diff in the PR body, as a "required CI step" section;
- ship the side-step script in scripts/ so the diff is runnable.

Rebase conflicts with current main: resolve them, then re-run locally:
- unit shard 1/10 and CV shard 6/6, CI=true, cold, with coverage;
- counts must equal the same shards on origin/main; record times both ways.

Open: `gh pr create --draft --repo MetaMask/metamask-mobile --head Prithpal-Sooriya:perf/jest-speed-phase1` (push the branch to the FORK remote only), title "perf(test): cut Jest CI time ~35-40% (lazy test imports + runtime tweaks) [DO NOT MERGE]". Add the label DO-NOT-MERGE (if it doesn't exist or you can't add it, say so in the title and the body).
PR body (concise, tables):
1. Summary + headline metrics: fork CI (4-vCPU) and local full-suite replica (110.6→56.2 CI min with AOT; mention no-AOT numbers).
2. What changed, per experiment, with how it works in 1-2 lines each.
3. Correctness: counts identical, 0 snapshot changes, 0 test-file edits, coverage delta (unit −0.23%, CV −3.3% with the file-universe caveat), +109 unit mocks now unused because X2 never loads their modules (outcomes unchanged), the eager-override list as a maintenance cost.
4. Known flakes seen on fork runs (usePerpsTerminateTwap, PredictLinks, TokenDetailsV1), each passing on rerun.
5. Phased adoption plan, one step per PR, biggest and easiest win first: (1) X2 + overrides; (2) X13; (3) X9 + CI side step; (4) Jest 30 (14 matcher renames + 3 test fixes, ~20s/unit shard); (5) X1 AOT, only on bigger runners or with a shared build artifact; (6) CI-only: CV on 2 workers (−35 to −45% locally), duration-balanced shards (−10 to −20%).
6. Rejected experiments, one line each: X3, X4, X5, X7, X10, X11 (V8 coverage; kept babel), X12, X14.
Deliverable: done: PR <url>. Budget 2h. Never push to origin. Never mark the PR ready.

## Checkpoints
- 2026-11-30T<now>Z, pre-CP1, env ready: fresh worktree of origin/main (4a4e5261ea0), env files copied, YARN_NM_MODE=hardlinks-global install + setup:expo (termsOfUseContent.ts generated); bench tooling staged on scratch branch f4410250b8d (untracked on the PR branch).
- 2026-11-30T11:44Z, CP1, pass: phase-1 port applied onto fresh origin/main (4a4e5261ea0) as perf/jest-speed-phase1 (ffe3e40e1d0 → 84ce07da48d): babel.config.tests.js + testSetup.js copied clean from c3e82fde50f (zero drift on main for those files), jest.config.js changes hand-applied on top of main's nanoid transpile addition (AOT block dropped), @jest/reporters patch + resolution, yarn.lock +39 lines, scripts/jest/{runtime-nocopy.js,merge-untested-coverage.mjs,untested-files-side-step.sh} (ROOT fix commit 6ad347362e8). Two single-file smoke runs green.
- 2026-11-30T11:58Z, CP3-equivalent (port, not a prototype — CP2/CP3 folded into the bench set): all runs done below; load avg 7-16 during benches (other agents), recorded per run.
- 2026-11-30T12:14Z, done: draft PR #40838 opened, DO-NOT-MERGE label applied.

## Result

**Done 2026-11-30T12:15Z.** Branch `perf/jest-speed-phase1` (84ce07da48d, pushed to fork, NOT origin) = origin/main 4a4e5261ea0 + X2 lazy imports w/ eager overrides, X13 runtime-nocopy (`scripts/jest/runtime-nocopy.js`), X9 untested-file side step (`@jest/reporters@29.7.0` yarn patch + `scripts/jest/untested-files-side-step.sh` + `scripts/jest/merge-untested-coverage.mjs`), testSetup preloads, moduleNameMapper `../../../../store` fix, CI-only testTimeout 10s (view 30s already on main). Zero test-file edits; no jest-perf tooling or workflows on the PR branch (tooling stayed untracked via .git/info/exclude; spec/ledger live on this scratch branch). DRAFT PR: https://github.com/MetaMask/metamask-mobile/pull/40838 (DO-NOT-MERGE label applied), ci.yml side-step diff in the PR body per spec.

**Local bench (exp `upstream-pr`, cold, CI=true, coverage on, cache /tmp/jest-perf/upstream-pr-cache):**

| shard×mode | runs | median | same-tree ref (origin/main, `baseline-check`, same env/hour) | pct same-env | stored P0 baseline | pct vs stored | peak RSS median | rssPct |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| unit 1/10 cold | 107.7 / 96.65 / 101.32 | **101.32s** | 366.93s (9159/9159) | **−72.4%** | 290.78s | **−65.2%** | 2195MB | −69.3% |
| unit cold + X9 side step | side 39.83s (1 run) | **141.15s** | 366.93s | **−61.5%** | 290.78s | −51.5% | — | — |
| cv 6/6 cold | 261.4 / 258.88 / 248.52 | **258.88s** | 600.12s (509/509) | **−56.9%** | 567.40s | **−54.4%** | 3460MB | −48.7% |

X9 side step merged 2730→10303 files (7573 empty maps added, shard coverage wins) in 39.83s local (fork CI: ~55s/unit job). Unit bench ran with JEST_SKIP_UNTESTED_FILES=1 + side step (CI shape); CV without (matches fork CI). Load avg 7–16 inflated both sides of each pair; the same-env pair is the fair comparison, stored-baseline pct is the required ledger figure (ledger gate column reads "fail" ONLY because stored-baseline counts are from older main — 9155/515 vs current main's 9159/509; counts vs origin/main are identical, see gate).

**Correctness gate: PASS (vs origin/main same shards, same env):**
- counts identical: unit 9159/9159 = 9159/9159, CV 509/509 = 509/509; 0 failed both sides; mock-audit runs 9159/9159 and 509/509 too.
- snapshotsChanged 0 everywhere; 0 obsolete/written.
- mock-audit diff vs baseline: unit **+109 new unused mocks** (exactly the accepted X2 property, same +109/+110 as ci-replica 1a/1b; outcomes unchanged), CV +0/−0. Diff: /tmp/jest-perf/mock-audit/upstream-pr-{unit,cv}.diff.txt.
- coverage delta (same-tree ref, cold, run-3 files): unit covered statements 46,528→39,371 (−15.4% shard-local, 2476 files with coveredness diffs — the known X2 shard-local property; full-suite fork replica measured −0.23% because other shards require those modules); CV covered lines 54,006→46,871 (−13.2% shard-local; file universe 6662→3180 required files under lazy imports; full-suite fork figure −3.3%). Merged unit coverage (X9 side applied) has all 10,303 files. Nothing hidden; mechanism = import-time-executed statements of never-required modules.
- Pre-push checks: `yarn lint:tsc` exit 0; prettier --check clean on all changed files (one trailing-space fix committed 84ce07da48d).

**Kept/rejected:** the port itself is KEPT as the phase-1 PR candidate — gate passes and the same-env gains (−61.5% unit incl side step, −56.9% CV) far exceed the keep rule; the fork CI numbers (critical path 705s vs 1070s, runner minutes 126–137 vs 220, unit step 231s vs 720s, CV step 264s vs 715s, green on rerun) are the PR's headline. Nothing rejected within this experiment; X1 AOT / X8 Jest 30 / CI-worker knobs deliberately excluded per the phased plan in the PR body.

**Effort:** ~2h (spec budget 2h): 25m env setup + baseline-check runs, 30m port + install + smoke, 45m benches + side step + mock audits, 20m checks/PR/bookkeeping. Bench-lock holds: baseline-check unit, baseline-check cv, upstream-pr unit ×3 (one hold), x9-side, upstream-pr cv ×3 (one hold), mock-audit unit, mock-audit cv — all released; no yarn install/setup while another executor held the lock (installs ran lock-free).
