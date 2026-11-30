#!/usr/bin/env node
import fs from 'fs';
import path from 'path';

function readArgs(argv) {
  const args = {};
  for (let i = 2; i < argv.length; i += 2) {
    args[argv[i].replace(/^--/, '')] = argv[i + 1];
  }
  return args;
}

function aggregate(dir) {
  const byKey = new Map();
  if (fs.existsSync(dir)) {
    for (const entry of fs.readdirSync(dir)) {
      if (!entry.endsWith('.jsonl')) continue;
      const content = fs.readFileSync(path.join(dir, entry), 'utf8');
      for (const line of content.split('\n')) {
        if (!line.trim()) continue;
        for (const row of JSON.parse(line)) {
          const key = `${row.file} :: ${row.name}`;
          const prev = byKey.get(key) ?? { ...row, used: false };
          prev.used = prev.used || row.used;
          byKey.set(key, prev);
        }
      }
    }
  }
  const all = [...byKey.values()];
  const unused = all
    .filter((r) => !r.used && r.kind === 'factory')
    .map((r) => `${r.file} :: ${r.name}`);
  unused.sort();
  const kinds = { factory: 0, automock: 0 };
  for (const r of all) kinds[r.kind] = (kinds[r.kind] ?? 0) + 1;
  const scopeOf = (r) =>
    r.file.includes('node_modules') || r.file.includes('testSetup') ? 'setup' : 'test';
  const unusedByScope = { setup: 0, test: 0 };
  for (const r of all)
    if (!r.used && r.kind === 'factory') unusedByScope[scopeOf(r)] += 1;
  return {
    total: all.length,
    unusedCount: unused.length,
    unusedByScope,
    unused,
    kinds,
  };
}

function unusedLinesFromSummary(file) {
  return new Set(
    fs
      .readFileSync(file, 'utf8')
      .split('\n')
      .filter((l) => l.includes(' :: ')),
  );
}

function main() {
  const args = readArgs(process.argv);
  if (args.diff) {
    const base = unusedLinesFromSummary(args.diff);
    const expFile = args.summary;
    const exp = new Set(unusedLinesFromSummary(expFile));
    const added = [...exp].filter((l) => !base.has(l));
    const removed = [...base].filter((l) => !exp.has(l));
    const out = [
      `new unused mocks vs ${args.diff}: ${added.length}`,
      ...added.sort(),
      '',
      `no-longer-unused vs ${args.diff}: ${removed.length}`,
      ...removed.sort(),
    ].join('\n');
    fs.writeFileSync(args.out, `${out}\n`);
    console.log(out);
    return;
  }
  if (!args.dir || !args.summary) {
    console.error('usage: report.mjs --dir <auditDir> --summary <outFile> [--diff <baselineSummary>]');
    process.exit(2);
  }
  const agg = aggregate(args.dir);
  const out = [
    `total registrations: ${agg.total} (factory: ${agg.kinds.factory ?? 0}, automock: ${agg.kinds.automock ?? 0})`,
    `unused registrations: ${agg.unusedCount} (test files: ${agg.unusedByScope.test}, setup files: ${agg.unusedByScope.setup})`,
    `automock registrations are counted but usage is not tracked (no factory to wrap); they are never flagged unused`,
    '',
    ...agg.unused,
  ].join('\n');
  fs.writeFileSync(args.summary, `${out}\n`);
  console.log(out);
}

main();
