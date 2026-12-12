import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { startServer, tag, postPacket, getPackets, T0 } from './helpers.js';

const s = await startServer();
after(() => s.close());

test('health', async () => {
  const res = await fetch(`${s.base}/healthz`);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true });
});

test('packet round trip keeps the exact bytes', async () => {
  const t = tag(0x100);
  const bytes = new Uint8Array(256);
  for (let i = 0; i < 256; i++) bytes[i] = 255 - i;
  const res = await postPacket(s.base, t, bytes);
  assert.equal(res.status, 204);
  const { status, body } = await getPackets(s.base, t);
  assert.equal(status, 200);
  assert.equal(body.now, s.clock.t);
  assert.equal(body.packets.length, 1);
  assert.deepEqual(new Uint8Array(Buffer.from(body.packets[0], 'base64')), bytes);
});

test('since filters inclusively and packets come oldest first', async () => {
  const t = tag(0x101);
  const start = s.clock.t;
  // 'a', 'b', 'e': no two differ only in bit 0 of the first byte (the bridged flag).
  await postPacket(s.base, t, Buffer.from('a'));
  s.advance(1000);
  await postPacket(s.base, t, Buffer.from('b'));
  s.advance(1000);
  await postPacket(s.base, t, Buffer.from('e'));
  const decode = (body) => body.packets.map((p) => Buffer.from(p, 'base64').toString());
  assert.deepEqual(decode((await getPackets(s.base, t, start)).body), ['a', 'b', 'e']);
  assert.deepEqual(decode((await getPackets(s.base, t, start + 1000)).body), ['b', 'e']);
  assert.deepEqual(decode((await getPackets(s.base, t, start + 1001)).body), ['e']);
  assert.deepEqual(decode((await getPackets(s.base, t, start + 5000)).body), []);
  // A bad "since" means the last 600 s.
  assert.deepEqual(decode((await getPackets(s.base, t, 'abc')).body), ['a', 'b', 'e']);
  // Unknown tag: empty list.
  assert.deepEqual((await getPackets(s.base, tag(0xdead), 0)).body.packets, []);
});

test('packets expire after 600 s', async () => {
  const t = tag(0x102);
  await postPacket(s.base, t, Buffer.from('old'));
  s.advance(300_000);
  await postPacket(s.base, t, Buffer.from('new'));
  s.advance(300_000);
  let body = (await getPackets(s.base, t, 0)).body;
  assert.equal(body.packets.length, 2, 'still alive at exactly 600 s');
  s.advance(1);
  body = (await getPackets(s.base, t, 0)).body;
  assert.deepEqual(body.packets.map((p) => Buffer.from(p, 'base64').toString()), ['new']);
  s.advance(300_000);
  s.app.sweep();
  assert.equal(s.app.packets.tags.has(t), false, 'timer sweep deletes the tag');
});

test('body size limits: 256 bytes ok, 257 too large, empty rejected', async () => {
  const t = tag(0x103);
  assert.equal((await postPacket(s.base, t, new Uint8Array(256))).status, 204);
  const big = await postPacket(s.base, t, new Uint8Array(257));
  assert.equal(big.status, 413);
  assert.deepEqual(await big.json(), { error: 'too_large' });
  const empty = await postPacket(s.base, t, new Uint8Array(0));
  assert.equal(empty.status, 400);
  assert.equal((await getPackets(s.base, t, 0)).body.packets.length, 1);
});

test('bad tags are rejected', async () => {
  for (const bad of ['ABCDEF0123456789', '0123', '0123456789abcdef0', 'zzzzzzzzzzzzzzzz', '']) {
    const res = await postPacket(s.base, bad, Buffer.from('x'));
    assert.equal(res.status, 400, bad);
    assert.deepEqual(await res.json(), { error: 'tag' });
    const g = await getPackets(s.base, bad, 0);
    assert.equal(g.status, 400, bad);
  }
});

test('per-tag cap keeps the newest 500, all of which a response can hold', async () => {
  const t = tag(0x104);
  const store = s.app.packets;
  for (let i = 0; i < 2005; i++) store.add(t, Buffer.from(String(i)));
  assert.equal(store.tags.get(t).entries.length, 500);
  assert.equal(store.tags.get(t).entries[0].data.toString(), '1505');
  const { body } = await getPackets(s.base, t, 0);
  assert.equal(body.packets.length, 500);
  // Everything held, oldest first.
  assert.equal(Buffer.from(body.packets[0], 'base64').toString(), '1505');
  assert.equal(Buffer.from(body.packets[499], 'base64').toString(), '2004');
});

test('tag cap drops the least recently posted tag', async () => {
  const s2 = await startServer();
  try {
    const store = s2.app.packets;
    for (let i = 0; i < 5000; i++) store.add(tag(i), Buffer.from('x'));
    store.add(tag(0), Buffer.from('y')); // tag 0 becomes the most recent
    assert.equal(store.tagCount, 5000);
    assert.equal((await postPacket(s2.base, tag(99_999), Buffer.from('z'))).status, 204);
    assert.equal(store.tagCount, 5000);
    assert.equal(store.tags.has(tag(1)), false, 'oldest tag dropped');
    assert.equal(store.tags.has(tag(0)), true);
    assert.equal(store.tags.has(tag(99_999)), true);
  } finally {
    await s2.close();
  }
});

test('clock starts at the test epoch', () => {
  assert.ok(s.clock.t >= T0);
});
