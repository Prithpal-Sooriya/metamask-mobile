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
