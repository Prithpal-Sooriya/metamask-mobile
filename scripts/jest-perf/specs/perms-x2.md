# Permutations with X2 (lazy imports)

X2 is in perf/jest-x2 @ b0160c28118. It's a babel.config.tests.js change: babel-preset-expo lazyImports plus an eager list. Alone it gave unit warm 87.9s (−62%) and cv warm 178.1s (−55%), but covered statements fall 15.7%, all import-time code. The captain asked for it to be tested in the stack. Adopting it is decided separately.

Base every combo on perf/jest-perm-x8+x1+x13+x9 @ 8d00902c41c (the current winner), on Jest 30. Branches perf/jest-perm2-<name>:
1. x8+x2: shows what X2 gives on Jest 30 without X1.
2. x8+x1+x2: the X1/X2 overlap. Check X1's AOT build actually emits the lazy-import transform (it must use babel.config.tests.js); if the AOT output ignores X2, fix that, within 1h.
3. x8+x1+x13+x9+x2: the full stack.
Also consider x8+x13+x2 if combo 2 shows that X1 adds under 5% on top of X2 (X1's build cost may then not pay for itself).

Measurement, as in specs/perms.md:
- unit 1/10 and cv 6/6: cold ×1, warm ×3.
- In the same lock hold, one valid x8-check (Jest 30, perf/jest-perm-x8+x1 minus x1 is fine, or the x8 tree) or baseline-check warm reference, after a seed run. Check the reference's RSS is at warm levels.
- Report % vs stored baseline and vs the same-hold reference, with load.
- Report X1's build time and X9's side-step time separately, and the net per-CI-job figure (wall + build + side step).

Gate: counts 9155/515, 0 snapshot changes, mock-audit 0 new. For coverage, the expected X2 drop (about −15.7% covered statements on unit) is allowed. Report the totals delta vs x2-alone and flag anything that drops beyond X2's own delta.
Deliverable: a Result table in this spec, committed on the winning perm2 branch, scoreboard regenerated.
Lock: the ci-replica executor is benching (one shard pair per hold). Alternate holds fairly with it: take one hold, then let it take one.
