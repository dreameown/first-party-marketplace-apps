const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');

const runtimeConfigPath = '/run/nas/smart-home/node-red.json';

function readRuntimeConfig() {
  return JSON.parse(fs.readFileSync(runtimeConfigPath, 'utf8'));
}

function isAuthorized(value, secret) {
  const expected = Buffer.from(`Bearer ${secret}`);
  const actual = Buffer.from(typeof value === 'string' ? value : '');
  return actual.length === expected.length && crypto.timingSafeEqual(actual, expected);
}

function postJson(url, secret, path, payload) {
  const body = JSON.stringify(payload);
  const target = new URL(path, url);
  return new Promise((resolve, reject) => {
    const request = http.request(target, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${secret}`,
        'Content-Type': 'application/json',
        'Content-Length': Buffer.byteLength(body),
      },
    }, (response) => {
      response.resume();
      if (response.statusCode >= 200 && response.statusCode < 300) {
        resolve();
        return;
      }
      reject(new Error(`gateway returned ${response.statusCode}`));
    });
    request.on('error', reject);
    request.end(body);
  });
}

module.exports = function registerAiFlowTrigger(RED, providedConfig) {
  const runtimeConfig = providedConfig || readRuntimeConfig();

  function AiFlowTrigger(config) {
    RED.nodes.createNode(this, config);
    const node = this;
    const workflowId = String(config.workflowId || '').trim();
    const name = String(config.name || '').trim();
    const endpoint = `/nexusgen/ai-flow/${node.id}`;
    let active = true;

    if (!workflowId || !name) {
      node.error('workflowId and name are required');
      return;
    }

    RED.httpNode.post(endpoint, (request, response) => {
      if (!active) {
        response.status(404).end();
        return;
      }
      if (!isAuthorized(request.headers.authorization, runtimeConfig.runtimeSecret)) {
        response.status(401).end();
        return;
      }
      const input = request.body && request.body.input;
      if (input === null || typeof input !== 'object' || Array.isArray(input)) {
        response.status(400).end();
        return;
      }
      node.send({ payload: input, nexusgen: { workflowId } });
      response.status(202).end();
    });

    const definition = {
      id: workflowId,
      name,
      description: String(config.description || '').trim(),
      inputSchema: JSON.parse(config.inputSchema || '{"type":"object","properties":{}}'),
      risk: Number.parseInt(config.risk, 10) || 0,
      endpoint: `http://node-red:1880${endpoint}`,
    };

    postJson(runtimeConfig.gatewayUrl, runtimeConfig.runtimeSecret, '/v1/workflows/register', definition)
      .then(() => node.status({ fill: 'green', shape: 'dot', text: 'registered' }))
      .catch((error) => {
        node.status({ fill: 'red', shape: 'ring', text: 'registration failed' });
        node.error(error);
      });

    node.on('close', (_removed, done) => {
      active = false;
      postJson(runtimeConfig.gatewayUrl, runtimeConfig.runtimeSecret, '/v1/workflows/unregister', { id: workflowId })
        .catch((error) => node.error(error))
        .finally(done);
    });
  }

  RED.nodes.registerType('nexusgen-ai-flow-trigger', AiFlowTrigger);
};
