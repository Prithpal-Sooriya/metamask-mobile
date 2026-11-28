#!/usr/bin/env node
import fs from 'fs';

const file = process.argv[2];
if (!file || !fs.existsSync(file)) {
  console.error(JSON.stringify({ error: 'missing coverage json' }));
  process.exit(1);
}
const data = JSON.parse(fs.readFileSync(file, 'utf8'));
let files = 0;
let statements = 0;
let coveredStatements = 0;
let branches = 0;
let coveredBranches = 0;
let functions = 0;
let coveredFunctions = 0;
const lineSets = new Map();
for (const [filePath, cov] of Object.entries(data)) {
  files += 1;
  const statementMap = cov.statementMap ?? {};
  const s = cov.s ?? {};
  for (const key of Object.keys(statementMap)) {
    statements += 1;
    if (s[key] > 0) coveredStatements += 1;
  }
  const b = cov.b ?? {};
  for (const key of Object.keys(b)) {
    for (const count of b[key] ?? []) {
      branches += 1;
      if (count > 0) coveredBranches += 1;
    }
  }
  const f = cov.f ?? {};
  for (const key of Object.keys(f)) {
    functions += 1;
    if (f[key] > 0) coveredFunctions += 1;
  }
  const lines = lineSets.get(filePath) ?? new Map();
  for (const key of Object.keys(statementMap)) {
    const start = statementMap[key]?.start?.line;
    if (start === undefined) continue;
    const prev = lines.get(start) ?? 0;
    lines.set(start, Math.max(prev, s[key] > 0 ? 1 : 0));
  }
  lineSets.set(filePath, lines);
}
let lines = 0;
let coveredLines = 0;
for (const linesMap of lineSets.values()) {
  for (const v of linesMap.values()) {
    lines += 1;
    coveredLines += v;
  }
}
console.log(
  JSON.stringify(
    {
      files,
      statements,
      coveredStatements,
      branches,
      coveredBranches,
      functions,
      coveredFunctions,
      lines,
      coveredLines,
    },
    null,
    2,
  ),
);
