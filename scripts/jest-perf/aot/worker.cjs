'use strict';

/* eslint-disable import-x/no-commonjs, import-x/no-nodejs-modules, no-undef, import-x/no-extraneous-dependencies --
 * Node CommonJS worker for the AOT mirror builder; runs outside the app
 * bundle and uses Jest's own internals. */

const fs = require('fs');
const path = require('path');
const vm = require('vm');

const ROOT = path.resolve(__dirname, '..', '..', '..');
const { helpers } = require('./transformer.cjs');
const { createScriptTransformer, shouldInstrument } = require('@jest/transform');

const CALLER_FLAGS = {
  supportsDynamicImport: typeof vm.SourceTextModule === 'function',
  supportsExportNamespaceFrom: false,
  supportsStaticESM: false,
  supportsTopLevelAwait: false,
};

let state;
let configHash;

async function initState() {
  if (state) {
    return state;
  }
  process.env.NODE_ENV = process.env.NODE_ENV ?? 'test';
  const configPath =
    process.env.AOT_BUILD_CONFIG ?? path.join(ROOT, 'jest.config.js');
  require(configPath);
  const jestConfig = require('jest-config');
  const { globalConfig, projectConfig } = await jestConfig.readConfig(
    { _: [], config: configPath },
    ROOT,
  );

  const config = { ...projectConfig };
  config.transform = (projectConfig.transform ?? []).map((entry) => {
    const pattern = entry[0];
    const entryPath = entry[1];
    if (
      typeof entryPath === 'string' &&
      entryPath.includes(
        path.join('scripts', 'jest-perf', 'aot', 'transformer.cjs'),
      )
    ) {
      return [pattern, 'babel-jest', { configFile: './babel.config.tests.js' }];
    }
    return entry;
  });

  const scriptTransformer = await createScriptTransformer(config);
  await scriptTransformer.loadTransformers();

  const babelJest = require('babel-jest').createTransformer({
    configFile: path.join(ROOT, 'babel.config.tests.js'),
  });

  configHash = helpers.computeConfigHash();

  state = {
    config,
    globalConfig,
    scriptTransformer,
    babelJest,
    coverageOptions: {
      collectCoverage: true,
      collectCoverageFrom: globalConfig.collectCoverageFrom ?? [],
    },
  };  return state;
}

async function processBatch(files) {
  const s = await initState();
  const results = [];
  for (const job of files) {
    const { file } = job;
    try {
      const sourceText = fs.readFileSync(file, 'utf8');
      if (!s.scriptTransformer.shouldTransform(file)) {
        results.push({ file, status: 'skipped' });
        continue;
      }
      const instrument = shouldInstrument(
        file,
        s.coverageOptions,
        s.config,
      );
      const variants = [false];
      if (instrument) {
        variants.push(true);
      }
      let wroteBytes = 0;
      const keys = [];
      const envHash = helpers.computeEnvHash(sourceText);
      const relPath = path.relative(s.config.rootDir, file);
      for (const instr of variants) {
        const key = helpers.computeKey(
          sourceText,
          relPath,
          instr,
          configHash,
          envHash,
        );
        const processed = s.babelJest.process(sourceText, file, {
          instrument: instr,
          ...CALLER_FLAGS,
          cacheFS: new Map(),
          config: s.config,
          configString: '',
          transformerConfig: { configFile: './babel.config.tests.js' },
        });
        if (typeof processed.code !== 'string') {
          throw new Error('transformer returned no code');
        }
        fs.mkdirSync(helpers.MIRROR_DIR, { recursive: true });
        const codePath = path.join(helpers.MIRROR_DIR, `${key}.js`);
        fs.writeFileSync(codePath, processed.code);
        wroteBytes += Buffer.byteLength(processed.code);
        if (processed.map != null) {
          const mapText =
            typeof processed.map === 'string'
              ? processed.map
              : JSON.stringify(processed.map);
          fs.writeFileSync(
            path.join(helpers.MIRROR_DIR, `${key}.map`),
            mapText,
          );
          wroteBytes += Buffer.byteLength(mapText);
        }
        keys.push(key);
      }
      results.push({ file, status: 'ok', keys, wroteBytes });
    } catch (error) {
      results.push({
        file,
        status: 'error',
        error: String(error && error.stack ? error.stack : error),
      });
    }
  }
  return results;
}

module.exports = { processBatch };
