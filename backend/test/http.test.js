import { test } from 'node:test';
import assert from 'node:assert/strict';
import { startServer, tag, token, postPacket, getPackets, postReports, getCells, rawRequest } from './helpers.js';
import { loadConfig } from '../src/config.js';

async function withServer(config, fn) {
  const s = await startServer(config);
  try {
    await fn(s);
  } finally {
    await s.close();
  }
}

test('API key on: every request except /healthz needs X-FF-Key', () =>
  withServer({ apiKey: 's3cret' }, async (s) => {
    assert.equal((await fetch(`${s.base}/healthz`)).status, 200);
    const none = await postPacket(s.base, tag(1), Buffer.from('x'));
    assert.equal(none.status, 401);
    assert.deepEqual(await none.json(), { error: 'unauthorized' });
    assert.equal((await postPacket(s.base, tag(1), Buffer.from('x'), { 'X-FF-Key': 'wrong' })).status, 401);
    assert.equal((await getPackets(s.base, tag(1), 0)).status, 401);
    assert.equal((await postReports(s.base, [{ cell: '1:1', token: token(1) }])).status, 401);
    assert.equal((await getCells(s.base, 1, 1, 1)).status, 401);
    assert.equal((await fetch(`${s.base}/nope`)).status, 401, 'unknown paths do not leak without a key');
    const key = { 'X-FF-Key': 's3cret' };
    assert.equal((await postPacket(s.base, tag(1), Buffer.from('x'), key)).status, 204);
    assert.equal((await getPackets(s.base, tag(1), 0, key)).body.packets.length, 1);
    assert.equal((await postReports(s.base, [{ cell: '1:1', token: token(1) }], key)).status, 204);
    assert.equal((await getCells(s.base, 1, 1, 1, key)).body.total, 1);
  }));

test('API key off: no header needed, a stray header is ignored', () =>
  withServer({ apiKey: '' }, async (s) => {
    assert.equal((await postPacket(s.base, tag(1), Buffer.from('x'))).status, 204);
    assert.equal((await postPacket(s.base, tag(1), Buffer.from('x'), { 'X-FF-Key': 'any' })).status, 204);
  }));

test('rate limiting answers 429 with Retry-After and refills with time', () =>
  withServer({ ratePerSec: 2, rateBurst: 3 }, async (s) => {
    for (let i = 0; i < 3; i++) assert.equal((await getCells(s.base, 0, 0, 1)).status, 200);
    const res = await fetch(`${s.base}/v1/crowd/cells?row=0&col=0&radius=1`);
    assert.equal(res.status, 429);
    assert.equal(res.headers.get('retry-after'), '1');
    assert.deepEqual(await res.json(), { error: 'rate_limited' });
    assert.equal((await fetch(`${s.base}/healthz`)).status, 200, 'health is never limited');
    s.advance(499);
    assert.equal((await getCells(s.base, 0, 0, 1)).status, 429);
    s.advance(1);
    assert.equal((await getCells(s.base, 0, 0, 1)).status, 200, 'one token after 500 ms at 2/s');
    assert.equal((await getCells(s.base, 0, 0, 1)).status, 429);
    s.advance(10_000);
    for (let i = 0; i < 3; i++) assert.equal((await getCells(s.base, 0, 0, 1)).status, 200, 'refilled to burst only');
    assert.equal((await getCells(s.base, 0, 0, 1)).status, 429);
  }));

test('Retry-After rounds up to whole seconds for slow rates', () =>
  withServer({ ratePerSec: 0.25, rateBurst: 1 }, async (s) => {
    assert.equal((await getCells(s.base, 0, 0, 1)).status, 200);
    const res = await fetch(`${s.base}/v1/crowd/cells?row=0&col=0&radius=1`);
    assert.equal(res.status, 429);
    assert.equal(res.headers.get('retry-after'), '4');
  }));

test('proxy headers are ignored when FF_TRUST_PROXY is off', () =>
  withServer({ ratePerSec: 1, rateBurst: 1, trustProxy: false }, async (s) => {
    assert.equal((await getCells(s.base, 0, 0, 1, { 'CF-Connecting-IP': '1.1.1.1' })).status, 200);
    assert.equal((await getCells(s.base, 0, 0, 1, { 'CF-Connecting-IP': '2.2.2.2' })).status, 429);
    assert.equal((await getCells(s.base, 0, 0, 1, { 'X-Forwarded-For': '3.3.3.3' })).status, 429);
  }));

test('proxy headers set the client address when FF_TRUST_PROXY is on', () =>
  withServer({ ratePerSec: 1, rateBurst: 1, trustProxy: true }, async (s) => {
    const cf = (ip) => ({ 'CF-Connecting-IP': ip });
    assert.equal((await getCells(s.base, 0, 0, 1, cf('1.1.1.1'))).status, 200);
    assert.equal((await getCells(s.base, 0, 0, 1, cf('1.1.1.1'))).status, 429);
    assert.equal((await getCells(s.base, 0, 0, 1, cf('2.2.2.2'))).status, 200);
    // CF-Connecting-IP wins over X-Forwarded-For.
    assert.equal((await getCells(s.base, 0, 0, 1, { ...cf('2.2.2.2'), 'X-Forwarded-For': '9.9.9.9' })).status, 429);
    // Otherwise the first X-Forwarded-For entry.
    const xff = (v) => ({ 'X-Forwarded-For': v });
    assert.equal((await getCells(s.base, 0, 0, 1, xff('4.4.4.4, 10.0.0.1'))).status, 200);
    assert.equal((await getCells(s.base, 0, 0, 1, xff('4.4.4.4, 10.0.0.2'))).status, 429);
    assert.equal((await getCells(s.base, 0, 0, 1, xff('5.5.5.5, 4.4.4.4'))).status, 200);
    // No header: the socket address.
    assert.equal((await getCells(s.base, 0, 0, 1)).status, 200);
    assert.equal((await getCells(s.base, 0, 0, 1)).status, 429);
  }));

test('a body that never ends is cut off', () =>
  withServer({ bodyTimeoutMs: 100 }, async (s) => {
    const head =
      `POST /v1/groups/${tag(1)}/packets HTTP/1.1\r\nHost: x\r\n` +
      'Content-Type: application/octet-stream\r\nContent-Length: 200\r\n\r\nonly-a-little';
    const { data, closed } = await rawRequest(s.port, head, { waitMs: 3000 });
    assert.match(data, /^HTTP\/1\.1 408 /);
    assert.match(data, /"error":"timeout"/);
    assert.equal(closed, true);
    assert.equal(s.app.packets.tagCount, 0);
    assert.equal((await fetch(`${s.base}/healthz`)).status, 200);
  }));

test('an oversized streamed body is refused without buffering it', () =>
  withServer({}, async (s) => {
    const head =
      `POST /v1/groups/${tag(1)}/packets HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n` +
      `200\r\n${'a'.repeat(0x200)}\r\n`;
    const { data, closed } = await rawRequest(s.port, head, { waitMs: 3000 });
    assert.match(data, /^HTTP\/1\.1 413 /);
    assert.equal(closed, true);
    const declared = `POST /v1/crowd/reports HTTP/1.1\r\nHost: x\r\nContent-Length: 999999\r\n\r\n{`;
    assert.match((await rawRequest(s.port, declared, { waitMs: 3000 })).data, /^HTTP\/1\.1 413 /);
  }));

test('unknown paths give 404 and wrong methods 405', async () =>
  withServer({}, async (s) => {
    for (const p of ['/', '/v1', '/v2/crowd/cells', `/v1/groups/${tag(1)}`, `/v1/groups/${tag(1)}/packets/`, '/healthz/']) {
      const res = await fetch(`${s.base}${p}`);
      assert.equal(res.status, 404, p);
      assert.deepEqual(await res.json(), { error: 'not_found' });
    }
    const cases = [
      ['DELETE', `/v1/groups/${tag(1)}/packets`],
      ['PUT', `/v1/groups/${tag(1)}/packets`],
      ['GET', '/v1/crowd/reports'],
      ['POST', '/v1/crowd/cells'],
      ['POST', '/healthz'],
    ];
    for (const [method, p] of cases) {
      const res = await fetch(`${s.base}${p}`, { method });
      assert.equal(res.status, 405, `${method} ${p}`);
      assert.deepEqual(await res.json(), { error: 'method' });
    }
  }));

test('the process survives garbage input', () =>
  withServer({}, async (s) => {
    const garbage = [
      'GARBAGE\r\n\r\n',
      'GET / HTTP/9.9\r\n\r\n',
      `GET /healthz HTTP/1.1\r\nHost: x\r\nX: ${'a'.repeat(40_000)}\r\n\r\n`,
      'POST /v1/crowd/reports HTTP/1.1\r\nHost: x\r\nContent-Length: abc\r\n\r\n',
      'POST /v1/crowd/reports HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n',
      'GET http://[::1/ HTTP/1.1\r\nHost: x\r\n\r\n',
      'GET /v1/crowd/cells?row=%ZZ&col=1&radius=1 HTTP/1.1\r\nHost: x\r\n\r\n',
      '\u0000\u0001\u0002\r\n\r\n',
    ];
    for (const g of garbage) await rawRequest(s.port, g, { waitMs: 1000 });
    // A client that disconnects mid-body.
    await new Promise((resolve) => {
      import('node:net').then(({ default: net }) => {
        const sock = net.connect(s.port, '127.0.0.1', () => {
          sock.write(`POST /v1/groups/${tag(2)}/packets HTTP/1.1\r\nHost: x\r\nContent-Length: 100\r\n\r\nabc`);
          setImmediate(() => {
            sock.destroy();
            resolve();
          });
        });
        sock.on('error', () => {});
      });
    });
    const weird = [
      ['POST', '/v1/crowd/reports', '{"v":1,"reports":[{"cell":"1:1","token":"' + 'f'.repeat(32) + '","__proto__":{"x":1}}]}'],
      ['POST', '/v1/crowd/reports', '{"v":1,"reports":' + '['.repeat(5000) + ']'.repeat(5000) + '}'],
      ['GET', '/v1/groups/%00%00/packets', undefined],
      ['GET', `/v1/groups/${tag(3)}/packets?since=99999999999999999999`, undefined],
      ['GET', `/v1/groups/${tag(3)}/packets?since=-5`, undefined],
      ['GET', '/v1/crowd/cells?row=999999999&col=-999999999&radius=40', undefined],
    ];
    for (const [method, p, body] of weird) {
      const res = await fetch(`${s.base}${p}`, { method, body });
      assert.ok(res.status < 500, `${method} ${p.slice(0, 40)} -> ${res.status}`);
      await res.arrayBuffer();
    }
    assert.equal((await fetch(`${s.base}/healthz`)).status, 200);
  }));

test('configuration from the environment', () => {
  const d = loadConfig({});
  assert.equal(d.port, 8787);
  assert.equal(d.host, '0.0.0.0');
  assert.equal(d.apiKey, '');
  assert.equal(d.minCount, 3);
  assert.equal(d.trustProxy, false);
  assert.equal(d.ratePerSec, 300);
  assert.equal(d.rateBurst, 600);
  assert.equal(d.tagRatePerSec, 40);
  assert.equal(d.tagRateBurst, 120);
  const c = loadConfig({
    PORT: '9000', HOST: '127.0.0.1', FF_API_KEY: 'k', FF_MIN_COUNT: '1', FF_TRUST_PROXY: '1',
    FF_RATE_PER_SEC: '5', FF_RATE_BURST: '10', FF_TAG_RATE_PER_SEC: '0', FF_TAG_RATE_BURST: '7',
  });
  assert.deepEqual(
    [c.port, c.host, c.apiKey, c.minCount, c.trustProxy, c.ratePerSec, c.rateBurst, c.tagRatePerSec, c.tagRateBurst],
    [9000, '127.0.0.1', 'k', 1, true, 5, 10, 0, 7],
  );
  assert.equal(loadConfig({ FF_TAG_RATE_PER_SEC: 'x', FF_TAG_RATE_BURST: '0' }).tagRatePerSec, 40);
  assert.equal(loadConfig({ FF_TAG_RATE_BURST: '0' }).tagRateBurst, 120);
  assert.equal(loadConfig({ PORT: 'abc', FF_MIN_COUNT: '0' }).port, 8787);
  assert.equal(loadConfig({ FF_MIN_COUNT: '0' }).minCount, 3);
});
