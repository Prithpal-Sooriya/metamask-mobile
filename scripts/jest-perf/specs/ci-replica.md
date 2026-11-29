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
