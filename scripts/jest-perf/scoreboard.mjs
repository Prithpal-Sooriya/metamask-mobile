#!/usr/bin/env node
import fs from 'fs';

const LEDGER = '/tmp/jest-perf/results.jsonl';
const OUT = '/tmp/jest-perf/scoreboard.md';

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

function fmt(v, digits = 2) {
  return v === null || v === undefined ? '-' : v.toFixed(digits);
}

function main() {
  const rows = readLedger();
  const groups = new Map();
  for (const row of rows) {
    const key = `${row.combo.join('+')}|${row.shard}|${row.mode}`;
    if (!groups.has(key)) {
      groups.set(key, {
        combo: row.combo.join('+'),
        shard: row.shard,
        mode: row.mode,
        walls: [],
        rss: [],
        gate: 'pending',
        runs: 0,
        passed: null,
        failed: null,
        total: null,
      });
    }
    const g = groups.get(key);
    g.walls.push(row.wallSec);
    g.rss.push(row.peakRssMB);
    g.runs += 1;
    if (row.passed !== null) {
      g.passed = row.passed;
      g.failed = row.failed;
      g.total = row.total;
    }
    if (row.gate === 'fail' || g.gate === 'fail') g.gate = 'fail';
    else if (row.gate === 'pass' || g.gate === 'pass') g.gate = 'pass';
    else if (row.gate === 'baseline') g.gate = 'baseline';
    else if (row.gate === 'pending-baseline') g.gate = 'pending-baseline';
    else if (row.gate === 'n/a') g.gate = 'n/a';
  }

  const baselines = new Map();
  for (const [, g] of groups) {
    if (g.combo === 'baseline') baselines.set(`${g.shard}|${g.mode}`, g);
  }

  const lines = [];
  lines.push('# Jest perf scoreboard');
  lines.push('');
  lines.push(`Generated: ${new Date().toISOString()}`);
  lines.push('');
  lines.push(
    '| combo | shard | mode | runs | median sec | pct vs P0 | peak RSS MB | rssPct | tests (P/F/T) | gate |',
  );
  lines.push('| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |');
  const sorted = [...groups.values()].sort((a, b) =>
    `${a.combo}|${a.shard}|${a.mode}`.localeCompare(`${b.combo}|${b.shard}|${b.mode}`),
  );
  for (const g of sorted) {
    const med = median(g.walls);
    const rssMed = median(g.rss);
    let pct = null;
    let rssPct = null;
    const base = baselines.get(`${g.shard}|${g.mode}`);
    if (g.combo === 'baseline') {
      pct = 0;
      rssPct = 0;
    } else if (base) {
      const baseMed = median(base.walls);
      const baseRssMed = median(base.rss);
      pct = ((baseMed - med) / baseMed) * 100;
      rssPct = baseRssMed > 0 ? ((rssMed - baseRssMed) / baseRssMed) * 100 : null;
    }
    const tests =
      g.passed === null ? '-' : `${g.passed}/${g.failed}/${g.total}`;
    lines.push(
      `| ${g.combo} | ${g.shard} | ${g.mode} | ${g.runs} | ${fmt(med, 1)} | ${fmt(pct, 1)} | ${fmt(rssMed, 0)} | ${fmt(rssPct, 1)} | ${tests} | ${g.gate} |`,
    );
  }
  lines.push('');
  fs.writeFileSync(OUT, lines.join('\n'));
  console.log(`scoreboard written: ${OUT} (${groups.size} combos)`);
}

main();
