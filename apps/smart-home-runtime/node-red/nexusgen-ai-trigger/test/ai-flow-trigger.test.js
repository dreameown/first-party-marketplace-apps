const assert = require('node:assert/strict');
const test = require('node:test');

const registerNode = require('../nodes/ai-flow-trigger');

function createRed() {
  const routes = new Map();
  let constructor;
  return {
    httpNode: {
      post(path, handler) {
        routes.set(path, handler);
      },
    },
    nodes: {
      createNode(node, config) {
        node.id = config.id;
        node.on = (event, handler) => {
          node.handlers[event] = handler;
        };
      },
      registerType(_name, value) {
        constructor = value;
      },
    },
    create(config) {
      const node = { handlers: {}, sent: [], send(message) { this.sent.push(message); }, status() {}, error() {} };
      constructor.call(node, config);
      return node;
    },
    routes,
  };
}

test('authorized invocation sends the configured input to the flow', () => {
  const red = createRed();
  registerNode(red, { gatewayUrl: 'http://gateway:39090', runtimeSecret: 'test-secret' });
  const node = red.create({ id: 'node-1', workflowId: 'evening', name: 'Evening', inputSchema: '{"type":"object","properties":{}}', risk: 1 });
  const handler = red.routes.get('/nexusgen/ai-flow/node-1');
  const response = { statusCode: 0, status(code) { this.statusCode = code; return this; }, end() {} };

  handler({ headers: { authorization: 'Bearer test-secret' }, body: { input: { scene: 'night' } } }, response);

  assert.equal(response.statusCode, 202);
  assert.deepEqual(node.sent, [{ payload: { scene: 'night' }, nexusgen: { workflowId: 'evening' } }]);
});

test('unauthorized invocation does not send a message', () => {
  const red = createRed();
  registerNode(red, { gatewayUrl: 'http://gateway:39090', runtimeSecret: 'test-secret' });
  const node = red.create({ id: 'node-1', workflowId: 'evening', name: 'Evening', inputSchema: '{"type":"object","properties":{}}', risk: 1 });
  const handler = red.routes.get('/nexusgen/ai-flow/node-1');
  const response = { statusCode: 0, status(code) { this.statusCode = code; return this; }, end() {} };

  handler({ headers: { authorization: 'Bearer wrong' }, body: { input: {} } }, response);

  assert.equal(response.statusCode, 401);
  assert.deepEqual(node.sent, []);
});
