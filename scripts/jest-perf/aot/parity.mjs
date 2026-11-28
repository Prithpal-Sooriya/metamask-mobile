#!/usr/bin/env node
/* eslint-disable import-x/no-extraneous-dependencies -- benchmark tooling
 * that deliberately uses Jest's own internals from node_modules. */
import fs from 'fs';
import path from 'path';
import { createRequire } from 'module';
import { execSync } from 'child_process';

const require = createRequire(import.meta.url);
const HERE = path.dirname(new URL(import.meta.url).pathname);
const ROOT = path.resolve(HERE, '..', '..', '..');
const { helpers } = require('./transformer.cjs');

process.env.NODE_ENV = process.env.NODE_ENV ?? 'test';
require(path.join(ROOT, 'jest.config.js'));

const { readConfig } = require('jest-config');
const { globalConfig, projectConfig } = await readConfig(
  { _: [], config: path.join(ROOT, 'jest.config.js') },
  ROOT,
);

const config = { ...projectConfig };
config.transform = (projectConfig.transform ?? []).map((entry) => {
  const pattern = entry[0];
  const entryPath = entry[1];
  if (
    typeof entryPath === 'string' &&
    entryPath.includes(path.join('scripts', 'jest-perf', 'aot', 'transformer.cjs'))
  ) {
    return [pattern, 'babel-jest', { configFile: './babel.config.tests.js' }];
  }
  return entry;
});

// The view shard runs jest.config.view.js; its testMatch/testPathIgnorePatterns
// decide instrumentation there, so parity must use that project config for the
// view coverage prediction, not the unit one.
require(path.join(ROOT, 'jest.config.view.js'));
const { globalConfig: viewGlobalConfig, projectConfig: viewProjectConfig } =
  await readConfig({ _: [], config: path.join(ROOT, 'jest.config.view.js') }, ROOT);
const viewConfig = { ...viewProjectConfig };
viewConfig.transform = config.transform;

const { createScriptTransformer, shouldInstrument } = require('@jest/transform');
const scriptTransformer = await createScriptTransformer(config);
await scriptTransformer.loadTransformers();

const babelJest = require('babel-jest').createTransformer({
  configFile: path.join(ROOT, 'babel.config.tests.js'),
});

const vm = require('vm');
const CALLER_FLAGS = {
  supportsDynamicImport: typeof vm.SourceTextModule === 'function',
  supportsExportNamespaceFrom: false,
  supportsStaticESM: false,
  supportsTopLevelAwait: false,
};

const unitCoverageOptions = {
  collectCoverage: true,
  collectCoverageFrom: globalConfig.collectCoverageFrom ?? [],
};
const viewCoverageOptions = {
  collectCoverage: true,
  collectCoverageFrom: viewGlobalConfig.collectCoverageFrom ?? [],
};

const JS_EXT_RE = /\.(c|m)?[jt]sx?$/;
const DECLARATION_RE = /\.d\.[cm]?tsx?$/;

function repoFiles() {
  const out = execSync('git ls-files app locales tests scripts .github .yarn/plugins', {
    cwd: ROOT,
    encoding: 'utf8',
    maxBuffer: 1024 * 1024 * 64,
  });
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

function sample(list, n) {
  if (list.length <= n) {
    return list;
  }
  const picked = [];
  const step = list.length / n;
  for (let i = 0; i < n; i += 1) {
    picked.push(list[Math.floor(i * step)]);
  }
  return picked;
}

function transformFresh(file, sourceText, instrument) {
  const processed = babelJest.process(sourceText, file, {
    instrument,
    ...CALLER_FLAGS,
    cacheFS: new Map(),
    config,
    configString: '',
    transformerConfig: { configFile: './babel.config.tests.js' },
  });
  const mapText =
    processed.map == null
      ? null
      : typeof processed.map === 'string'
        ? processed.map
        : JSON.stringify(processed.map);
  return { code: processed.code, mapText };
}

function verifyFile(file) {
  const sourceText = fs.readFileSync(file, 'utf8');
  if (!scriptTransformer.shouldTransform(file)) {
    return { file, status: 'not-transformed' };
  }
  const instrumented =
    shouldInstrument(file, unitCoverageOptions, config) ||
    shouldInstrument(file, viewCoverageOptions, viewConfig);
  const variants = [false];
  if (instrumented) {
    variants.push(true);
  }
  const envHash = helpers.computeEnvHash(sourceText);
  const relPath = path.relative(config.rootDir, file);
  const configHash = helpers.computeConfigHash();
  const out = { file, status: 'ok', variants: [] };
  for (const instrument of variants) {
    const key = helpers.computeKey(sourceText, relPath, instrument, configHash, envHash);
    const jsPath = path.join(helpers.MIRROR_DIR, `${key}.js`);
    const mapPath = path.join(helpers.MIRROR_DIR, `${key}.map`);
    if (!fs.existsSync(jsPath)) {
      out.variants.push({ instrument, status: 'no-mirror-entry' });
      continue;
    }
    const mirrorCode = fs.readFileSync(jsPath, 'utf8');
    const mirrorMap = fs.existsSync(mapPath)
      ? fs.readFileSync(mapPath, 'utf8')
      : null;
    const fresh = transformFresh(file, sourceText, instrument);
    const codeMatch = fresh.code === mirrorCode;
    const mapMatch =
      (fresh.mapText ?? null) === (mirrorMap ?? null);
    const served = helpers.isEnabled()
      ? require('./transformer.cjs').process(sourceText, file, {
          instrument,
          ...CALLER_FLAGS,
          config,
          configString: '',
          transformerConfig: {},
        })
      : null;
    const servedMatch =
      served == null || (served.code === mirrorCode && served.map != null === (mirrorMap != null));
    if (!codeMatch || !mapMatch || !servedMatch) {
      out.status = 'diff';
      out.variants.push({ instrument, status: 'diff', codeMatch, mapMatch, servedMatch });
    } else {
      out.variants.push({ instrument, status: 'match' });
    }
  }
  return out;
}

function main() {
  if (!helpers.isEnabled()) {
    console.error('aot mirror manifest.json absent — nothing to verify');
    process.exit(2);
  }
  const repo = repoFiles().map((f) => { try { return fs.realpathSync(f); } catch { return null; } }).filter(Boolean).sort();
  const nmCandidates = [];
  const nmRoot = path.join(ROOT, 'node_modules');
  const baseConfig = require(path.join(ROOT, 'jest.config.js'));
  const altMatch = ((baseConfig.transformIgnorePatterns ?? [])[0] ?? '').match(
    /^node_modules\/\(\?\!\((.*)\)\)$/
  );
  const altRegexes = altMatch[1].split('|').map((alt) => new RegExp(`^(?:${alt})`));
  for (const top of fs.readdirSync(nmRoot, { withFileTypes: true })) {
    if (top.name.startsWith('.')) {
      continue;
    }
    const consider = top.name.startsWith('@')
      ? fs
          .readdirSync(path.join(nmRoot, top.name), { withFileTypes: true })
          .filter((s) => !s.name.startsWith('.'))
          .map((s) => `${top.name}/${s.name}`)
      : [top.name];
    for (const name of consider) {
      if (altRegexes.some((re) => re.test(`${name}/`))) {
        const dir = path.join(nmRoot, name);
        const walk = (d) => {
          for (const e of fs.readdirSync(d, { withFileTypes: true })) {
            const full = path.join(d, e.name);
            if (e.isDirectory()) {
              walk(full);
            } else if (JS_EXT_RE.test(e.name) && !DECLARATION_RE.test(e.name)) {
              nmCandidates.push(full);
            }
          }
        };
        try {
          walk(dir);
        } catch {}
      }
    }
  }
  const nmFiles = nmCandidates.sort();

  const instrumentedApp = repo.filter((f) =>
    shouldInstrument(f, unitCoverageOptions, config),
  );
  const otherRepo = repo.filter((f) => !instrumentedApp.includes(f));

  const samples = [
    ...sample(nmFiles, 100).map((f) => ({ f, bucket: 'node_modules' })),
    ...sample(instrumentedApp, 100).map((f) => ({ f, bucket: 'instrumented-app' })),
    ...sample(otherRepo, 100).map((f) => ({ f, bucket: 'other' })),
  ];

  let match = 0;
  let diff = 0;
  let noEntry = 0;
  let notTransformed = 0;
  const notTransformedByBucket = {};
  const diffs = [];
  for (const { f, bucket: sampleBucket } of samples) {
    if (!fs.existsSync(f)) {
      continue;
    }
    const r = verifyFile(f);
    if (r.status === 'not-transformed') {
      notTransformedByBucket[sampleBucket] =
        (notTransformedByBucket[sampleBucket] ?? 0) + 1;
      notTransformed += 1;
      continue;
    }
    if (r.status === 'diff') {
      diff += 1;
      diffs.push(r);
    } else if (r.variants.every((v) => v.status === 'match')) {
      match += 1;
    } else if (r.variants.every((v) => v.status === 'no-mirror-entry')) {
      noEntry += 1;
    } else {
      diff += 1;
      diffs.push(r);
    }
  }
  console.log(
    `parity: sampled=${samples.length} match=${match} diff=${diff} no-mirror-entry=${noEntry} not-transformed=${notTransformed} (${JSON.stringify(notTransformedByBucket)}) testOS=${process.env.TEST_OS ?? ''}`,
  );
  for (const d of diffs.slice(0, 5)) {
    console.error(JSON.stringify(d, null, 2));
  }
  process.exit(diff === 0 ? 0 : 1);
}

main();
