/* eslint-disable import-x/no-commonjs, import-x/no-nodejs-modules */
'use strict';

const path = require('path');

const base = require(path.join(__dirname, '..', '..', '..', 'jest.config.js'));

module.exports = {
  ...base,
  rootDir: path.join(__dirname, '..', '..', '..'),
  transform: {
    ...base.transform,
    '^.+\\.[jt]sx?$': [require.resolve('./transformer.cjs'), {}],
  },
  setupFilesAfterEnv: [
    ...(base.setupFilesAfterEnv ?? []),
    require.resolve('./auditSetup.cjs'),
  ],
};
