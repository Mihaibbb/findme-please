import { test } from 'node:test';
import assert from 'node:assert/strict';
import { startServer, token, postReports, getCells } from './helpers.js';

async function withServer(config, fn) {
  const s = await startServer(config);
  try {
    await fn(s);
  } finally {
    await s.close();
  }
}

test('one token is counted once however often it reports', () =>
  withServer({}, async (s) => {
    for (let i = 0; i < 5; i++) {
      assert.equal((await postReports(s.base, [{ cell: '10:20', token: token(1) }])).status, 204);
      s.advance(60_000);
    }
    const { status, body } = await getCells(s.base, 10, 20, 1);
    assert.equal(status, 200);
    assert.equal(body.windowSeconds, 180);
    assert.equal(body.now, s.clock.t);
    assert.equal(body.total, 1);
    assert.deepEqual(body.cells, [{ cell: '10:20', count: 1 }]);
  }));

test('a token that moves is counted only in its new cell', () =>
  withServer({}, async (s) => {
    await postReports(s.base, [{ cell: '0:0', token: token(1) }]);
    s.advance(1000);
    await postReports(s.base, [{ cell: '0:1', token: token(1) }]);
    const { body } = await getCells(s.base, 0, 0, 2);
    assert.equal(body.total, 1);
    assert.deepEqual(body.cells, [{ cell: '0:1', count: 1 }]);
  }));

test('reports expire after 180 s', () =>
  withServer({}, async (s) => {
    await postReports(s.base, [{ cell: '5:5', token: token(1) }]);
    s.advance(60_000);
    await postReports(s.base, [{ cell: '5:5', token: token(2) }]);
    s.advance(120_000);
    assert.equal((await getCells(s.base, 5, 5, 1)).body.total, 2, 'exactly 180 s old still counts');
    s.advance(1);
    assert.equal((await getCells(s.base, 5, 5, 1)).body.total, 1);
    s.advance(60_000);
    const { body } = await getCells(s.base, 5, 5, 1);
    assert.equal(body.total, 0);
    assert.deepEqual(body.cells, []);
    assert.equal(s.app.crowd.tokenCount, 0);
  }));

test('total is the sum of the returned counts; cells below the minimum are hidden and not counted', () =>
  withServer({ minCount: 3 }, async (s) => {
    const reports = [];
    for (let i = 0; i < 4; i++) reports.push({ cell: '1:1', token: token(100 + i) });
    for (let i = 0; i < 3; i++) reports.push({ cell: '2:2', token: token(200 + i) });
    for (let i = 0; i < 2; i++) reports.push({ cell: '0:0', token: token(300 + i) });
    reports.push({ cell: '9:9', token: token(400) }); // outside the square
    assert.equal((await postReports(s.base, reports)).status, 204);
    const { body } = await getCells(s.base, 1, 1, 1);
    assert.equal(body.total, 7);
    assert.deepEqual(body.cells, [
      { cell: '1:1', count: 4 },
      { cell: '2:2', count: 3 },
    ]);
  }));

test('the radius square handles negative rows and columns', () =>
  withServer({}, async (s) => {
    const cells = ['-3:-3', '-1:-1', '0:0', '1:1', '-3:3', '3:-3', '-4:0', '0:4', '4:4', '-0:-0', '-1:-0001'];
    const reports = cells.map((cell, i) => ({ cell, token: token(i + 1) }));
    assert.equal((await postReports(s.base, reports)).status, 204);
    const { body } = await getCells(s.base, 0, 0, 3);
    // Inside: -3:-3, -1:-1, 0:0 (x2, "-0:-0" is 0:0), 1:1, -3:3, 3:-3, -1:-1 (again).
    assert.equal(body.total, 8);
    const map = Object.fromEntries(body.cells.map((c) => [c.cell, c.count]));
    assert.deepEqual(map, { '-3:-3': 1, '-1:-1': 2, '0:0': 2, '1:1': 1, '-3:3': 1, '3:-3': 1 });
    assert.deepEqual(body.cells.slice(0, 2).map((c) => c.count), [2, 2]);
    // A square centred in negative space.
    const neg = (await getCells(s.base, -4, -2, 1)).body;
    // Rows -5..-3, columns -3..-1: only -3:-3.
    assert.equal(neg.total, 1);
    assert.deepEqual(neg.cells, [{ cell: '-3:-3', count: 1 }]);
  }));

test('query parameters are validated', () =>
  withServer({}, async (s) => {
    for (const q of ['row=1&col=1', 'row=1&col=1&radius=0', 'row=1&col=1&radius=41', 'row=a&col=1&radius=1',
      'col=1&radius=1', 'row=1.5&col=1&radius=1', 'row=1&col=1&radius=-1']) {
      const res = await fetch(`${s.base}/v1/crowd/cells?${q}`);
      assert.equal(res.status, 400, q);
    }
    assert.equal((await getCells(s.base, -1, -1, 40)).status, 200);
  }));

test('batch size limits and malformed reports give 400 and change nothing', () =>
  withServer({}, async (s) => {
    const ok = { cell: '1:1', token: token(1) };
    const many = Array.from({ length: 51 }, (_, i) => ({ cell: '1:1', token: token(i + 1) }));
    const fifty = many.slice(0, 50);
    const bad = [
      [],
      many,
      [{ cell: '1:1' }],
      [{ token: token(1) }],
      [{ cell: '1:1', token: token(1).toUpperCase().replace(/0/g, 'A') }],
      [{ cell: '1:1', token: 'abc' }],
      [{ cell: '12345678:1', token: token(1) }],
      [{ cell: '1:123456789', token: token(1) }],
      [{ cell: '1;1', token: token(1) }],
      [{ cell: ' 1:1', token: token(1) }],
      [{ cell: 11, token: token(1) }],
      [ok, null],
      [ok, 'x'],
      [ok, [1]],
    ];
    for (const reports of bad) {
      const res = await postReports(s.base, reports);
      assert.equal(res.status, 400, JSON.stringify(reports).slice(0, 80));
      assert.ok(typeof (await res.json()).error === 'string');
    }
    for (const raw of ['', 'null', '[]', '{', '{"v":2,"reports":[]}', `{"reports":[${JSON.stringify(ok)}]}`,
      `{"v":"1","reports":[${JSON.stringify(ok)}]}`, '{"v":1,"reports":{}}', '"text"', '\u0000ÿ']) {
      const res = await postReports(s.base, raw);
      assert.equal(res.status, 400, raw);
    }
    assert.equal(s.app.crowd.tokenCount, 0, 'nothing stored from bad batches');
    assert.equal((await postReports(s.base, fifty)).status, 204);
    assert.equal(s.app.crowd.tokenCount, 50);
    const huge = JSON.stringify({ v: 1, reports: [ok], pad: 'x'.repeat(20_000) });
    assert.equal((await postReports(s.base, huge)).status, 413);
  }));

test('token cap drops the oldest token', () =>
  withServer({}, async (s) => {
    const crowd = s.app.crowd;
    crowd.maxTokens = 3;
    crowd.report(token(1), 0, 0);
    crowd.report(token(2), 0, 0);
    crowd.report(token(3), 0, 0);
    crowd.report(token(1), 0, 1); // token 1 refreshed
    crowd.report(token(4), 0, 0);
    assert.deepEqual([...crowd.tokens.keys()], [token(3), token(1), token(4)]);
    assert.equal(crowd.query(0, 0, 1, 1).total, 3);
  }));
