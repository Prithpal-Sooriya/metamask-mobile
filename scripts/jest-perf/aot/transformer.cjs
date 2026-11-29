'use strict';

/* eslint-disable import-x/no-commonjs, import-x/no-nodejs-modules, no-undef --
 * Node CommonJS by design: this file is a Jest transformer entry loaded by
 * jest's require, not an app module. */

const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const ROOT = path.resolve(__dirname, '..', '..', '..');
const MIRROR_DIR = path.join(ROOT, 'node_modules', '.cache', 'jest-aot');
const MANIFEST_PATH = path.join(MIRROR_DIR, 'manifest.json');
const AOT_VERSION = '1';

const ENV_REF_RE = /process\.env\.([A-Z0-9_]+)/g;

const INLINER_EXCLUDED_ENV = new Set([
  'NODE_ENV',
  'JEST_WORKER_ID',
  'EXPO_OS',
  'EXPO_SERVER',
  'EXPO_BASE_URL',
  'APPIUM_SESSION_REUSE',
  'COLLECT_HERMES_CPUPROFILES',
]);

const CONFIG_HASH_FILES = [
  'babel.config.js',
  'babel.config.tests.js',
  'scripts/react-compiler.js',
  'yarn.lock',
  'jest.config.js',
  'jest.config.view.js',
];

const CALLER_FLAGS = {
  supportsDynamicImport: typeof vm.SourceTextModule === 'function',
  supportsExportNamespaceFrom: false,
  supportsStaticESM: false,
  supportsTopLevelAwait: false,
};

function sha1(input) {
  return crypto.createHash('sha1').update(input).digest('hex');
}

function listReactCompilerInputs() {
  const entries = [];
  const rcDir = path.join(ROOT, 'scripts', 'react-compiler');
  const rcFile = `${rcDir}.js`;
  if (fs.existsSync(rcFile)) {
    entries.push('scripts/react-compiler.js');
  } else if (fs.existsSync(rcDir)) {
    const walk = (dir, prefix) => {
      for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const rel = `${prefix}${entry.name}`;
        if (entry.isDirectory()) {
          walk(path.join(dir, entry.name), `${rel}/`);
        } else if (entry.isFile()) {
          entries.push(`scripts/react-compiler/${rel}`);
        }
      }
    };
    walk(rcDir, '');
  }
  return entries;
}

const CONFIG_INPUT_FILES = [
  ...CONFIG_HASH_FILES.filter(
    (f) => f !== 'scripts/react-compiler.js' || fs.existsSync(path.join(ROOT, f)),
  ),
  ...listReactCompilerInputs(),
];

function computeConfigHash() {
  const parts = [AOT_VERSION, '\0'];
  for (const rel of CONFIG_INPUT_FILES) {
    let content = '';
    try {
      content = fs.readFileSync(path.join(ROOT, rel), 'utf8');
    } catch {
      content = '';
    }
    parts.push(`${rel}\0${content}\0`);
  }
  parts.push(`transformer\0${readSelf()}\0`);
  parts.push(`NODE_ENV=${process.env.NODE_ENV ?? ''}\0`);
  parts.push(`BABEL_ENV=${process.env.BABEL_ENV ?? ''}\0`);
  for (const [flag, value] of Object.entries(CALLER_FLAGS)) {
    parts.push(`${flag}=${value}\0`);
  }
  return sha1(parts.join(''));
}

let selfContent;
function readSelf() {
  if (selfContent === undefined) {
    try {
      selfContent = fs.readFileSync(__filename, 'utf8');
    } catch {
      selfContent = '';
    }
  }
  return selfContent;
}

function computeEnvHash(sourceText) {
  const names = new Set();
  ENV_REF_RE.lastIndex = 0;
  let match;
  while ((match = ENV_REF_RE.exec(sourceText)) !== null) {
    if (!INLINER_EXCLUDED_ENV.has(match[1])) {
      names.add(match[1]);
    }
  }
  if (names.size === 0) {
    return '0';
  }
  const parts = [...names]
    .sort()
    .map((name) => `${name}=${process.env[name] ?? ''}`);
  return sha1(parts.join('\n'));
}

function computeKey(sourceText, repoRelPath, instrument, configHash, envHash) {
  return sha1(
    `${repoRelPath}\0${sourceText}\0${instrument ? 'instrument' : ''}\0${configHash}\0${envHash}`,
  );
}

let enabled;
function isEnabled() {
  if (enabled === undefined) {
    enabled =
      process.env.JEST_AOT !== '0' && fs.existsSync(MANIFEST_PATH);
  }
  return enabled;
}

const configHashSingleton = { value: undefined };

function getConfigHash() {
  if (configHashSingleton.value === undefined) {
    configHashSingleton.value = computeConfigHash();
  }
  return configHashSingleton.value;
}

let fallbackTransformer;
function getFallbackTransformer() {
  if (fallbackTransformer === undefined) {
    fallbackTransformer = require('babel-jest').createTransformer({
      configFile: path.join(ROOT, 'babel.config.tests.js'),
    });
  }
  return fallbackTransformer;
}

function repoRelPath(sourcePath, rootDir) {
  return path.relative(rootDir, sourcePath);
}

function aotCacheKey(sourceText, sourcePath, options) {
  const rootDir = options.config?.rootDir ?? ROOT;
  return computeKey(
    sourceText,
    repoRelPath(sourcePath, rootDir),
    Boolean(options.instrument),
    getConfigHash(),
    computeEnvHash(sourceText),
  );
}

function logMiss(sourcePath) {
  try {
    fs.mkdirSync(path.dirname('/tmp/jest-perf'), { recursive: true });
    fs.appendFileSync(
      `/tmp/jest-perf/aot-miss-${process.pid}.log`,
      `${sourcePath}\n`,
    );
  } catch {
    // miss logging is best effort
  }
}

module.exports = {
  canInstrument: true,
  getCacheKey(sourceText, sourcePath, options) {
    if (!isEnabled()) {
      return getFallbackTransformer().getCacheKey(
        sourceText,
        sourcePath,
        options,
      );
    }
    return aotCacheKey(sourceText, sourcePath, options);
  },
  process(sourceText, sourcePath, options) {
    if (!isEnabled()) {
      return getFallbackTransformer().process(
        sourceText,
        sourcePath,
        options,
      );
    }
    const key = aotCacheKey(sourceText, sourcePath, options);
    const codePath = path.join(MIRROR_DIR, `${key}.js`);
    let code;
    try {
      code = fs.readFileSync(codePath, 'utf8');
    } catch {
      logMiss(sourcePath);
      return getFallbackTransformer().process(
        sourceText,
        sourcePath,
        options,
      );
    }
    let map;
    try {
      map = JSON.parse(fs.readFileSync(path.join(MIRROR_DIR, `${key}.map`), 'utf8'));
    } catch {
      map = undefined;
    }
    return map === undefined ? { code } : { code, map };
  },
};

module.exports.helpers = {
  AOT_VERSION,
  MIRROR_DIR,
  MANIFEST_PATH,
  CALLER_FLAGS,
  isEnabled,
  computeKey,
  computeConfigHash,
  computeEnvHash,
  aotCacheKey,
};
