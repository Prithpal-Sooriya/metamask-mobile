# Stage 1b: make the final stack pass the full suite (config only)

The full replica (59b3a1442e7) shows 259 unit + 3 CV failures on the stack, plus 2 suites that fail to load. The hard rules still apply: we may change babel.config.tests.js, jest.config*.js, testSetup*, package.json and .yarn/patches. We may not change test files, app/ source, import paths or assertions.

1. Triage. For each failing file, list it once (with its count) and attribute it by running that one file with --runInBand on: base (p0), Jest 30 alone (perf/jest-x8 tree or equivalent), x2 alone (perf/jest-x2), and the stack. Produce a table: file | failures | caused by X2 / X8 / X1 / X13 / X9 / interaction.
2. Fix, config only:
   - X2 failures: extend the eager exemption in babel.config.tests.js. Prefer targeted entries (the mocked module specifiers, or an override for the affected test dirs) over making whole trees eager. For each entry, measure that unit-1 and cv-6 warm don't regress by more than about 3%.
   - X8 or other failures with a config or patch fix: apply it.
   - Anything that can only be fixed by editing a test file (e.g. the nested afterEach in WatchlistFullScreenView, which Jest 30 rejects): do NOT edit it. List each one with the exact one-line change it would need, for the captain to decide.
3. Re-run the full STACK arm (all 16 shards, cold, with the per-job extras, one shard per lock hold) plus base anchors unit-1/cv-6. Gate: 0 failures apart from the listed test-edit-only items, 0 snapshot changes. Mock audit: the +110 X2 unused mocks are accepted; flag anything new. Coverage: report both arms. For CV, make the file universes comparable (apply X9's side merge to CV too, or compare on the intersection) and state which you did.
Deliverable: append "Result 1b" to specs/ci-replica.md and commit on perf/jest-ci-replica. Budget: 3h fix work plus about 1.5h bench. If X2 can't be made green within the budget, also produce the full-suite result for the stack without X2 (x8+x1+x13+x9), so we have a green fallback.
