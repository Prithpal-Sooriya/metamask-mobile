/* eslint-disable import-x/no-commonjs, import-x/no-nodejs-modules */
'use strict';

const path = require('path');

const HELPER_PATH = path.join(__dirname, 'helper.cjs');

function isJestObject(obj, scope) {
  if (
    obj.type === 'CallExpression' &&
    obj.callee.type === 'Identifier' &&
    /^_?getJestObj/.test(obj.callee.name)
  ) {
    return true;
  }
  return (
    obj.type === 'Identifier' &&
    obj.name === 'jest' &&
    !scope.hasBinding('jest')
  );
}

module.exports = function mockAuditPlugin({ types: t }) {
  const seen = new WeakSet();

  function helperCall(method, argsNodes) {
    const requireCall = t.callExpression(t.identifier('require'), [
      t.stringLiteral(HELPER_PATH),
    ]);
    const helper = t.sequenceExpression([t.numericLiteral(0), requireCall]);
    const member = t.memberExpression(helper, t.identifier(method), false);
    return t.callExpression(member, argsNodes);
  }

  function wrappedFactory(nameNode, factoryNode) {
    const mark = helperCall('mark', [t.cloneNode(nameNode)]);
    const apply = t.callExpression(
      t.memberExpression(factoryNode, t.identifier('apply')),
      [t.thisExpression(), t.identifier('arguments')],
    );
    return t.functionExpression(
      null,
      [],
      t.blockStatement([t.expressionStatement(mark), t.returnStatement(apply)]),
    );
  }

  function automockFactory(nameNode) {
    const mark = helperCall('mark', [t.cloneNode(nameNode)]);
    const generate = t.callExpression(
      t.memberExpression(
        t.identifier('jest'),
        t.identifier('createMockFromModule'),
      ),
      [t.cloneNode(nameNode)],
    );
    return t.functionExpression(
      null,
      [],
      t.blockStatement([
        t.expressionStatement(mark),
        t.returnStatement(generate),
      ]),
    );
  }

  return {
    visitor: {
      CallExpression(path, state) {
        const node = path.node;
        let member = null;
        if (t.isMemberExpression(node.callee) && !node.callee.computed) {
          member = node.callee;
        } else if (
          t.isSequenceExpression(node.callee) &&
          t.isMemberExpression(
            node.callee.expressions[node.callee.expressions.length - 1],
          ) &&
          !node.callee.expressions[node.callee.expressions.length - 1].computed
        ) {
          member = node.callee.expressions[node.callee.expressions.length - 1];
        }
        if (!member) return;
        const prop = member.property;
        if (
          !t.isIdentifier(prop) ||
          (prop.name !== 'mock' && prop.name !== 'doMock')
        ) {
          return;
        }
        if (!isJestObject(member.object, path.scope)) return;
        if (seen.has(node.callee)) return;

        const args = node.arguments;
        if (args.length === 0) return;
        const nameArg = args[0];
        if (!t.isStringLiteral(nameArg)) return;

        const testPath = state.file?.opts?.filename ?? '<unknown>';
        const kind = args.length >= 2 ? 'factory' : 'automock';
        const register = helperCall('register', [
          t.cloneNode(nameArg),
          t.stringLiteral(testPath),
          t.stringLiteral(kind),
        ]);

        let newArgs;
        if (args.length >= 2 && t.isFunction(args[1])) {
          newArgs = [
            nameArg,
            wrappedFactory(nameArg, args[1]),
            ...args.slice(2),
          ];
        } else if (args.length === 1) {
          newArgs = [nameArg, automockFactory(nameArg)];
        } else {
          return;
        }

        const newCall = t.callExpression(node.callee, newArgs);
        seen.add(node.callee);
        path.replaceWith(t.sequenceExpression([register, newCall]));
      },
    },
  };
};
