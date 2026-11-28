/* eslint-disable import-x/no-commonjs */
'use strict';

const helper = require('./helper.cjs');

if (typeof afterAll === 'function') {
  afterAll(() => helper.flush());
}
