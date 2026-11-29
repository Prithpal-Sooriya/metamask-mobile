#!/usr/bin/env node
import fs from 'fs';

const LEDGER = '/tmp/jest-perf/results.jsonl';

function readArgs(argv) {
  const args = {};
  const start = argv[2] === 'append' ? 3 : 2;
  for (let i = start; i < argv.length; i += 2) {
    if (!argv[i].startsWith('--')) continue;
    args[argv[i].replace(/^--/, '')] = argv[i + 1];
  }
  return args;
}

function readLedger() {
  if (!fs.existsSync(LEDGER)) return [];
  return fs
    .readFileSync(LEDGER, 'utf8')
    .split('\n')
    .filter((l) => l.trim())
    .map((l) => JSON.parse(l))
    .filter((r) => !r.contaminated);
}

function median(values) {
  if (values.length === 0) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  if (sorted.length % 2 === 1) return sorted[mid];
  return (sorted[mid - 1] + sorted[mid]) / 2;
}

function groupKey(row) {
  return `${row.combo.join('+')}|${row.shard}|${row.mode}`;
}

function parseJestResult(resultJsonPath, outBase) {
  const empty = {
    passed: null,
    failed: null,
    pending: null,
    total: null,
    suites: null,
    snapshotsChanged: null,
  };
  if (!resultJsonPath || !fs.existsSync(resultJsonPath)) return empty;
  let data;
  try {
    data = JSON.parse(fs.readFileSync(resultJsonPath, 'utf8'));
  } catch {
    return empty;
  }
  const snap = data.snapshot ?? {};
  const snapshotsChanged =
    (snap.added ?? 0) +
    (snap.removed ?? 0) +
    (snap.updated ?? 0) +
    (snap.unmatched ?? 0) +
    (snap.filesAdded ?? 0) +
    (snap.filesRemoved ?? 0) +
    (snap.filesUpdated ?? 0) +
    (snap.filesUnmatched ?? 0);
  const failing = [];
  for (const suite of data.testResults ?? []) {
    for (const assertion of suite.assertionResults ?? []) {
      if (assertion.status === 'failed') {
        failing.push(`${suite.name} > ${assertion.fullName}`);
      }
    }
  }
  if (outBase) {
    fs.writeFileSync(
      `${outBase}.failing.json`,
      JSON.stringify(failing.sort(), null, 2),
    );
  }
  return {
    passed: data.numPassedTests ?? null,
    failed: data.numFailedTests ?? null,
    pending: data.numPendingTests ?? null,
    total: data.numTotalTests ?? null,
    suites: data.numTotalTestSuites ?? null,
    snapshotsChanged,
  };
}

function main() {
  const args = readArgs(process.argv);
  if (args.exp === undefined) {
    console.error('usage: ledger.mjs append --exp <exp> --combo <ids> --shard <shard> --mode <mode> --run <n> --wallSec <s> --peakRssMB <mb> --status <n> --resultJson <path> --commit <sha> [--unusedMocksNew <n>] [--gateNa 1]');
    process.exit(2);
  }
  const rows = readLedger();
  const run = Number(args.run);
  const wallSec = Number(args.wallSec);
  const peakRssMB = Number(args.peakRssMB);
  const status = Number(args.status);
  const combo = (args.combo ?? args.exp).split(',').map((s) => s.trim());
  const resultBase = args.resultJson?.replace(/\.json$/, '');
  const counts = parseJestResult(args.resultJson, resultBase);

  const current = {
    exp: args.exp,
    combo,
    shard: args.shard,
    mode: args.mode,
    run,
    wallSec,
    medianSec: null,
    pctVsBaseline: null,
    peakRssMB,
    rssPctVsBaseline: null,
    passed: counts.passed,
    failed: counts.failed,
    pending: counts.pending,
    total: counts.total,
    snapshotsChanged: counts.snapshotsChanged,
    unusedMocksNew: Number(args.unusedMocksNew ?? 0),
    gate: null,
    commit: args.commit,
    timestamp: new Date().toISOString(),
    status,
  };

  const groupRows = rows.filter(
    (r) =>
      groupKey(r) === `${combo.join('+')}|${args.shard}|${args.mode}` ||
      (r.exp === args.exp &&
        r.combo.join('+') === combo.join('+') &&
        r.shard === args.shard &&
        r.mode === args.mode),
  );
  const groupWalls = [...groupRows.map((r) => r.wallSec), wallSec];
  current.medianSec = round(median(groupWalls));

  const isBaseline = combo.join('+') === 'baseline';
  const gateNa = args.gateNa === '1';
  const baselineRows = rows.filter((r) => r.combo.join('+') === 'baseline');
  if (gateNa) {
    current.gate = 'n/a';
  } else if (isBaseline) {
    current.pctVsBaseline = 0;
    current.rssPctVsBaseline = 0;
    current.gate = 'baseline';
  } else {
    const baseSame = baselineRows.filter(
      (r) => r.shard === args.shard && r.mode === args.mode,
    );
    const baseAny = baseSame.length > 0 ? baseSame : baselineRows.filter((r) => r.shard === args.shard);
    if (baseAny.length > 0) {
      const baseMedian = median(baseAny.map((r) => r.wallSec));
      const baseRssMedian = median(baseAny.map((r) => r.peakRssMB));
      current.pctVsBaseline = round(((baseMedian - current.medianSec) / baseMedian) * 100);
      if (baseRssMedian > 0) {
        current.rssPctVsBaseline = round(((current.peakRssMB - baseRssMedian) / baseRssMedian) * 100);
      }
      const ref = baseAny[0];
      const countsMatch =
        current.passed !== null &&
        current.passed === ref.passed &&
        current.failed === ref.failed &&
        current.pending === ref.pending &&
        current.total === ref.total &&
        (current.snapshotsChanged ?? 0) === (ref.snapshotsChanged ?? 0);
      current.gate = countsMatch && status === 0 ? 'pass' : 'fail';
    } else {
      current.gate = 'pending-baseline';
    }
  }

  fs.appendFileSync(LEDGER, `${JSON.stringify(current)}\n`);
  console.log(JSON.stringify(current));
}

function round(v) {
  if (v === null || v === undefined || Number.isNaN(v)) return null;
  return Math.round(v * 100) / 100;
}

main();
