/* eslint-disable import-x/no-commonjs, import-x/no-nodejs-modules */
'use strict';

const path = require('path');
const { createTransformer } = require('babel-jest');
const babel = require('@babel/core');

const REPO_ROOT = path.join(__dirname, '..', '..', '..');
const base = createTransformer({
  configFile: path.join(REPO_ROOT, 'babel.config.tests.js'),
});

const AUDIT_FLAG = /getJestObj|jest\s*\.\s*(mock|doMock)\s*\(/;
const TEST_FILE = /\.(test|spec)\.[jt]sx?$/;

function isTestFile(sourcePath) {
  return (
    !sourcePath.includes(`${path.sep}node_modules${path.sep}`) &&
    TEST_FILE.test(sourcePath)
  );
}

module.exports = {
  canInstrument: true,
  getCacheKey(sourceText, sourcePath, transformOptions) {
    return `mock-audit-v3|${base.getCacheKey(sourceText, sourcePath, transformOptions)}`;
  },
  process(sourceText, sourcePath, transformOptions) {
    const result = base.process(sourceText, sourcePath, transformOptions);
    const code = typeof result === 'string' ? result : result.code;
    if (!AUDIT_FLAG.test(code) || !isTestFile(sourcePath)) return result;
    try {
      const audited = babel.transformSync(code, {
        babelrc: false,
        configFile: false,
        compact: false,
        sourceType: 'unambiguous',
        filename: sourcePath,
        inputSourceMap: typeof result === 'string' ? undefined : result.map,
        plugins: [require('./auditBabelPlugin.cjs')],
      });
      return { code: audited.code, map: audited.map };
    } catch (err) {
      process.stderr.write(`[mock-audit] pass 2 skipped for ${sourcePath}: ${err.message}\n`);
      return result;
    }
  },
};
