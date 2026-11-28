/* eslint-disable import-x/no-commonjs, import-x/no-nodejs-modules */
'use strict';

const fs = require('fs');
const path = require('path');

const registrations = [];
const used = new Set();
let flushed = false;

const outDir = process.env.JEST_MOCK_AUDIT_DIR;

exports.register = (name, file, kind) => {
  registrations.push({ name, file, kind });
};

exports.mark = (name) => {
  used.add(name);
};

exports.flush = () => {
  if (flushed || !outDir) return;
  flushed = true;
  if (registrations.length === 0) return;
  const rows = registrations.map((r) => ({
    ...r,
    used: used.has(r.name),
  }));
  const file = path.join(outDir, `${process.pid}-${Date.now()}.jsonl`);
  fs.appendFileSync(file, `${JSON.stringify(rows)}\n`);
};
