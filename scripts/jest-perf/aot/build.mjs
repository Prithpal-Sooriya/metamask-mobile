#!/usr/bin/env node
/* eslint-disable import-x/no-extraneous-dependencies -- benchmark tooling
 * that deliberately uses Jest's own internals from node_modules. */
import fs from 'fs';
import os from 'os';
import path from 'path';
import { createRequire } from 'module';
import { execSync } from 'child_process';
import { performance } from 'perf_hooks';

const require = createRequire(import.meta.url);
const HERE = path.dirname(new URL(import.meta.url).pathname);
const ROOT = path.resolve(HERE, '..', '..', '..');
const { helpers } = require('./transformer.cjs');
const { Worker } = require('jest-worker');

const kind = process.argv[2];
const force = process.argv.includes('--force');

if (kind !== 'unit' && kind !== 'view') {
  console.error('usage: build.mjs <unit|view> [--force]');
  process.exit(2);
}

const configPath =
  kind === 'view'
    ? path.join(ROOT, 'jest.config.view.js')
    : path.join(ROOT, 'jest.config.js');

if (kind === 'view' && !process.env.TEST_OS) {
  console.error('view build requires TEST_OS to be set');
  process.exit(2);
}

process.env.NODE_ENV = process.env.NODE_ENV ?? 'test';
require(configPath);

const baseConfig = require(path.join(ROOT, 'jest.config.js'));
const ignorePattern = (baseConfig.transformIgnorePatterns ?? [])[0] ?? '';
const altMatch = ignorePattern.match(/^node_modules\/\(\?\!\((.*)\)\)$/);
if (!altMatch) {
  console.error(`cannot parse transformIgnorePatterns: ${ignorePattern}`);
  process.exit(2);
}
const altRegexes = altMatch[1]
  .split('|')
  .map((alt) => new RegExp(`^(?:${alt})`));

const JS_EXT_RE = /\.(c|m)?[jt]sx?$/;
// TypeScript declaration files cannot be parsed by this repo's Babel config
// (baseline Jest fails on them too if ever transformed), and no test requires
// them, so the builder skips them entirely.
const DECLARATION_RE = /\.d\.[cm]?tsx?$/;

// Jest's transformIgnorePatterns regex is unanchored: an alternative like
// `react-native` prefix-matches `react-native-reanimated/...`, so those
// packages ARE transformed at runtime and must be walked.
function matchesAllowlist(relDir) {
  return altRegexes.some((re) => re.test(`${relDir}/`));
}

function* walkDir(dir, depth = 0) {
  let entries;
  try {
    entries = fs.readdirSync(dir, { withFileTypes: true });
  } catch {
    return;
  }
  for (const entry of entries) {
    if (entry.name.startsWith('.')) {
      continue;
    }
    const full = path.join(dir, entry.name);
    let isDir = entry.isDirectory();
    if (entry.isSymbolicLink()) {
      try {
        isDir = fs.statSync(full).isDirectory();
      } catch {
        continue;
      }
    }
    if (isDir) {
      yield* walkDir(full, depth + 1);
    } else if (JS_EXT_RE.test(entry.name) && !DECLARATION_RE.test(entry.name)) {
      yield full;
    }
  }
}

function collectNodeModulesFiles() {
  const nmRoot = path.join(ROOT, 'node_modules');
  const files = [];
  let dirs = 0;
  for (const top of fs.readdirSync(nmRoot, { withFileTypes: true })) {
    if (top.name.startsWith('.')) {
      continue;
    }
    if (top.name.startsWith('@')) {
      const scopeDir = path.join(nmRoot, top.name);
      for (const sub of fs.readdirSync(scopeDir, { withFileTypes: true })) {
        if (sub.name.startsWith('.')) {
          continue;
        }
        if (matchesAllowlist(`${top.name}/${sub.name}`)) {
          dirs += 1;
          for (const file of walkDir(path.join(scopeDir, sub.name))) {
            files.push(file);
          }
        }
      }
    } else if (matchesAllowlist(top.name)) {
      dirs += 1;
      for (const file of walkDir(path.join(nmRoot, top.name))) {
        files.push(file);
      }
    }
  }
  return { files, dirs };
}

function repoFiles() {
  const out = execSync(
    'git ls-files app locales tests scripts .github .yarn/plugins',
    { cwd: ROOT, encoding: 'utf8', maxBuffer: 1024 * 1024 * 64 },
  );
  // Repo .d.ts files (e.g. app/declarations/*) can be required by tests via
  // moduleNameMapper, so they stay in; only node_modules declarations (never
  // required at runtime, and refused by Babel) are skipped in walkDir.
  const files = out
    .split('\n')
    .filter(Boolean)
    .filter((f) => JS_EXT_RE.test(f))
    .map((f) => path.join(ROOT, f));
  const generated = path.join(ROOT, 'app/util/termsOfUse/termsOfUseContent.ts');
  if (fs.existsSync(generated) && !files.includes(generated)) {
    files.push(generated);
  }
  return files;
}

async function main() {
  const started = performance.now();
  const manifestExists = fs.existsSync(helpers.MANIFEST_PATH);
  if (force || !manifestExists) {
    fs.rmSync(helpers.MIRROR_DIR, { recursive: true, force: true });
  }
  fs.mkdirSync(helpers.MIRROR_DIR, { recursive: true });
  try {
    for (const entry of fs.readdirSync('/tmp/jest-perf')) {
      if (entry.startsWith('aot-miss-')) {
        try {
          fs.rmSync(path.join('/tmp/jest-perf', entry));
        } catch {}
      }
    }
  } catch {}

  const repo = repoFiles();
  const nm = collectNodeModulesFiles();
  const candidates = [...new Set([...repo, ...nm.files])]
    .map((f) => {
      try {
        return fs.realpathSync(f);
      } catch {
        return null;
      }
    })
    .filter(Boolean)
    .sort();
  console.log(
    `kind=${kind} candidates=${candidates.length} (repo=${repo.length}, node_modules=${nm.files.length}, nmDirs=${nm.dirs})`,
  );

  const numWorkers = Math.max(1, os.availableParallelism() - 2);
  const CHUNK = 128;
  const chunks = [];
  for (let i = 0; i < candidates.length; i += CHUNK) {
    chunks.push(candidates.slice(i, i + CHUNK).map((file) => ({ file })));
  }

  const worker = new Worker(path.join(HERE, 'worker.cjs'), {
    forkOptions: {
      execArgv: [],
      env: { ...process.env, AOT_BUILD_CONFIG: configPath, JEST_WORKER_ID: '1' },
    },
    maxRetries: 0,
    numWorkers,
  });

  let ok = 0;
  let skipped = 0;
  let failed = 0;
  let bytes = 0;
  let keys = 0;
  let instrumentedFiles = 0;
  const errors = [];
  let done = 0;

  await Promise.all(
    chunks.map(async (chunk) => {
      const results = await worker.processBatch(chunk);
      for (const r of results) {
        if (r.status === 'ok') {
          ok += 1;
          bytes += r.wroteBytes;
          keys += r.keys.length;
          if (r.keys.length > 1) {
            instrumentedFiles += 1;
          }
        } else if (r.status === 'skipped') {
          skipped += 1;
        } else {
          failed += 1;
          errors.push(r);
        }
      }
      done += 1;
      if (done % 20 === 0 || done === chunks.length) {
        console.log(
          `progress ${done}/${chunks.length} ok=${ok} skipped=${skipped} failed=${failed}`,
        );
      }
    }),
  );

  // A handful of files are refused by Babel itself (declaration-ish TS,
  // files Babel ignores). Baseline Jest fails on those files the same way,
  // which proves they are never loaded by tests; the runtime transformer
  // falls back to babel-jest for them, so they only cost a miss. Tolerate a
  // bounded set and record it in the manifest, but treat a large failure
  // count as a broken build.
  const failureTolerance = Math.max(50, Math.floor(candidates.length * 0.005));
  if (failed > failureTolerance) {
    for (const e of errors.slice(0, 10)) {
      console.error(`ERROR ${e.file}\n${e.error}`);
    }
    console.error(
      `${failed} files failed (> tolerance ${failureTolerance}); manifest NOT written`,
    );
    await worker.end();
    process.exit(1);
  }
  if (failed > 0) {
    for (const e of errors) {
      console.warn(`WARN babel refused ${e.file}`);
    }
  }

  await worker.end();

  const elapsed = (performance.now() - started) / 1000;
  let manifest = {};
  try {
    manifest = JSON.parse(fs.readFileSync(helpers.MANIFEST_PATH, 'utf8'));
  } catch {}
  manifest.version = helpers.AOT_VERSION;
  manifest[kind] = {
    candidates: candidates.length,
    transformed: ok,
    skipped,
    failed,
    babelFailedFiles: errors.map((e) => path.relative(ROOT, e.file)),
    instrumentedFiles,
    keys,
    bytes,
    seconds: Math.round(elapsed * 10) / 10,
    testOS: kind === 'view' ? process.env.TEST_OS : undefined,
    createdAt: new Date().toISOString(),
  };
  const manifestTmp = `${helpers.MANIFEST_PATH}.tmp`;
  fs.writeFileSync(manifestTmp, JSON.stringify(manifest, null, 2));
  fs.renameSync(manifestTmp, helpers.MANIFEST_PATH);

  console.log(
    `build ${kind} done in ${elapsed.toFixed(1)}s: transformed=${ok} instrumentedFiles=${instrumentedFiles} skipped=${skipped} failed=${failed} mirrorBytes=${bytes} (${(bytes / 1024 / 1024).toFixed(1)} MB)`,
  );
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
