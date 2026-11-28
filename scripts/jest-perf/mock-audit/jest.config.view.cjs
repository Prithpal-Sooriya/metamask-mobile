/* eslint-disable import-x/no-commonjs, import-x/no-nodejs-modules */
'use strict';

const path = require('path');

const view = require(path.join(__dirname, '..', '..', '..', 'jest.config.view.js'));

module.exports = {
  ...view,
  rootDir: path.join(__dirname, '..', '..', '..'),
  transform: {
    ...view.transform,
    '^.+\\.[jt]sx?$': [require.resolve('./transformer.cjs'), {}],
  },
  setupFilesAfterEnv: [
    ...(view.setupFilesAfterEnv ?? []),
    require.resolve('./auditSetup.cjs'),
  ],
};
