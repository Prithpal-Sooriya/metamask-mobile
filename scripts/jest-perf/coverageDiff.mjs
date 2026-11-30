#!/usr/bin/env node
import fs from 'fs';

const [aPath, bPath] = process.argv.slice(2);
if (!aPath || !bPath) {
  console.error('usage: coverageDiff.mjs <a.json> <b.json>');
  process.exit(2);
}

const read = (p) => JSON.parse(fs.readFileSync(p, 'utf8'));
const a = read(aPath);
const b = read(bPath);

const lineCoverage = (cov) => {
  const lines = new Map();
  const statementMap = cov.statementMap ?? {};
  const s = cov.s ?? {};
  for (const key of Object.keys(statementMap)) {
    const start = statementMap[key]?.start?.line;
    if (start === undefined) continue;
    lines.set(start, Math.max(lines.get(start) ?? 0, s[key] > 0 ? 1 : 0));
  }
  return lines;
};

const countCovered = (map, counts) => {
  let covered = 0;
  let total = 0;
  for (const key of Object.keys(map ?? {})) {
    total += 1;
    if ((counts?.[key] ?? 0) > 0) covered += 1;
  }
  return { covered, total };
};

const files = new Set([...Object.keys(a), ...Object.keys(b)]);
const diffs = [];
let onlyInA = 0;
let onlyInB = 0;
for (const file of files) {
  if (!(file in b)) {
    onlyInA += 1;
    diffs.push({ file, kind: 'only-in-a' });
    continue;
  }
  if (!(file in a)) {
    onlyInB += 1;
    diffs.push({ file, kind: 'only-in-b' });
    continue;
  }
  const linesA = lineCoverage(a[file]);
  const linesB = lineCoverage(b[file]);
  const changedLines = [];
  for (const [line, covered] of linesA) {
    if ((linesB.get(line) ?? 0) !== covered) changedLines.push(line);
  }
  for (const [line, covered] of linesB) {
    if (!linesA.has(line) && covered > 0) changedLines.push(line);
  }
  const stmtA = countCovered(a[file].statementMap, a[file].s);
  const stmtB = countCovered(b[file].statementMap, b[file].s);
  const entry = {
    file,
    kind: 'coveredness',
    changedCoveredLines: changedLines.length,
    lineNumbers: changedLines.slice(0, 20),
    statementsCovered: [stmtA.covered, stmtB.covered],
    statementsTotal: [stmtA.total, stmtB.total],
  };
  if (
    changedLines.length > 0 ||
    stmtA.covered !== stmtB.covered ||
    stmtA.total !== stmtB.total
  ) {
    diffs.push(entry);
  }
}

const out = {
  filesA: Object.keys(a).length,
  filesB: Object.keys(b).length,
  onlyInA,
  onlyInB,
  filesWithDiffs: diffs.length,
  diffs: diffs.slice(0, 100),
};
console.log(JSON.stringify(out, null, 2));
