// A packet is stored once per tag; a self-published copy replaces a bridged one
// (docs/DECISIONS.md 57).
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { PacketStore } from '../src/packetStore.js';
import { startServer, tag, postPacket, getPackets, T0 } from './helpers.js';

const s = await startServer();
after(() => s.close());

// A packet as the phone builds it: flags byte, then a frame (here 40 fixed bytes).
function packet(n, { bridged = false } = {}) {
  const bytes = Buffer.alloc(41, n & 255);
  bytes[0] = bridged ? 0x01 : 0x00;
  bytes[1] = n >> 8;
  return bytes;
}

const decode = (body) => body.packets.map((p) => Buffer.from(p, 'base64'));

test('the same packet posted twice is stored once and both posts get 204', async () => {
  const t = tag(0x200);
  assert.equal((await postPacket(s.base, t, packet(1))).status, 204);
  assert.equal((await postPacket(s.base, t, packet(1))).status, 204);
  assert.equal((await postPacket(s.base, t, packet(1, { bridged: true }))).status, 204);
  assert.equal((await postPacket(s.base, t, packet(1, { bridged: true }))).status, 204);
  const list = decode((await getPackets(s.base, t, 0)).body);
  assert.equal(list.length, 1);
  assert.deepEqual(list[0], packet(1));
});

test('the same bytes under two tags are two packets', async () => {
  await postPacket(s.base, tag(0x201), packet(2));
  await postPacket(s.base, tag(0x202), packet(2));
  assert.equal((await getPackets(s.base, tag(0x201), 0)).body.packets.length, 1);
  assert.equal((await getPackets(s.base, tag(0x202), 0)).body.packets.length, 1);
});

test('a self-published copy replaces a bridged one and comes back as new', async () => {
  const t = tag(0x203);
  await postPacket(s.base, t, packet(3, { bridged: true }));
  s.advance(1000);
  await postPacket(s.base, t, packet(4));
  s.advance(1000);
  const afterFirstFetch = s.clock.t;
  assert.equal((await postPacket(s.base, t, packet(3))).status, 204);
  const all = decode((await getPackets(s.base, t, 0)).body);
  // One copy of packet 3, flag clear, after packet 4: it took the receive time of the
  // self-published post.
  assert.deepEqual(all, [packet(4), packet(3)]);
  // A phone that fetched up to before the replacement still gets it.
  assert.deepEqual(decode((await getPackets(s.base, t, afterFirstFetch)).body), [packet(3)]);
  assert.equal(s.app.packets.packetCount >= 2, true);
});

test('a bridged copy after a self-published one is dropped', async () => {
  const t = tag(0x204);
  await postPacket(s.base, t, packet(5));
  s.advance(1000);
  assert.equal((await postPacket(s.base, t, packet(5, { bridged: true }))).status, 204);
  const list = decode((await getPackets(s.base, t, 0)).body);
  assert.deepEqual(list, [packet(5)]);
});

test('only bit 0 of the first byte is ignored', async () => {
  const t = tag(0x205);
  const other = packet(6);
  other[0] = 0x02; // an unknown flag bit makes it a different packet
  await postPacket(s.base, t, packet(6));
  await postPacket(s.base, t, other);
  const changedFrame = packet(6);
  changedFrame[40] ^= 0xff;
  await postPacket(s.base, t, changedFrame);
  assert.equal((await getPackets(s.base, t, 0)).body.packets.length, 3);
});

test('a packet whose stored copy expired is stored again', () => {
  let now = T0;
  const store = new PacketStore({ now: () => now });
  assert.equal(store.add('t', packet(7)), 'stored');
  now += 600_000;
  assert.equal(store.add('t', packet(7)), 'duplicate', 'still alive at exactly 600 s');
  now += 1;
  assert.equal(store.add('t', packet(7)), 'stored');
  assert.equal(store.list('t', 0).length, 1);
});

test('replaced copies expire with the packets and the tag goes away', () => {
  let now = T0;
  const store = new PacketStore({ now: () => now });
  for (let i = 0; i < 10; i++) store.add('t', packet(i, { bridged: true }));
  now += 1000;
  for (let i = 0; i < 10; i++) assert.equal(store.add('t', packet(i)), 'replaced');
  assert.equal(store.packetCount, 10);
  assert.equal(store.list('t', 0).length, 10);
  now += 600_001;
  store.sweep();
  assert.equal(store.tags.has('t'), false);
  assert.equal(store.packetCount, 0);
});

test('the cap of 500 per tag counts stored packets and memory stays bounded', () => {
  let now = T0;
  const store = new PacketStore({ now: () => now });
  // Every packet bridged first, then replaced by its self-published copy.
  for (let i = 0; i < 1500; i++) {
    store.add('t', packet(i, { bridged: true }));
    now += 1;
    store.add('t', packet(i));
    assert.ok(store.tags.get('t').entries.length <= store.maxPerTag);
  }
  assert.equal(store.packetCount, 500);
  const list = store.list('t', 0);
  assert.equal(list.length, 500);
  assert.deepEqual(list[0], packet(1000));
  assert.deepEqual(list[499], packet(1499));
  assert.ok(list.every((p) => p[0] === 0));
  // Bridged copies of packets that were pushed out are stored again.
  assert.equal(store.add('t', packet(0, { bridged: true })), 'stored');
  assert.equal(store.packetCount, 500);
});

test('a response holds the newest 500 even with replaced copies in between', () => {
  let now = T0;
  const store = new PacketStore({ now: () => now });
  for (let i = 0; i < 400; i++) store.add('t', packet(i, { bridged: true }));
  for (let i = 0; i < 400; i++) store.add('t', packet(i));
  for (let i = 400; i < 600; i++) store.add('t', packet(i));
  const list = store.list('t', 0);
  assert.equal(list.length, 500);
  assert.deepEqual(list[499], packet(599));
});

test('random sequences give the same result as a plain model, with expiry and caps', () => {
  // The model keeps whole packets in an array and compares them byte by byte.
  let seed = 12345;
  const rnd = (n) => {
    seed = (Math.imul(seed, 1103515245) + 12345) >>> 0;
    return (seed >>> 8) % n;
  };
  for (let run = 0; run < 300; run++) {
    let now = T0;
    const maxPerTag = 1 + rnd(8);
    const ttlMs = 10 + rnd(40);
    const store = new PacketStore({ now: () => now, maxPerTag, ttlMs });
    const model = new Map(); // tag -> [{ t, bytes }]
    for (let step = 0; step < 120; step++) {
      now += rnd(6);
      const tagName = `t${rnd(3)}`;
      const bytes = Buffer.from([rnd(4) << 1 | rnd(2), rnd(3), rnd(2)]);
      let list = (model.get(tagName) ?? []).filter((p) => p.t >= now - ttlMs);
      const same = (a, b) => (a[0] & 0xfe) === (b[0] & 0xfe) && a.subarray(1).equals(b.subarray(1));
      const i = list.findIndex((p) => same(p.bytes, bytes));
      let expected = 'stored';
      if (i >= 0) {
        if ((bytes[0] & 1) || !(list[i].bytes[0] & 1)) expected = 'duplicate';
        else {
          list.splice(i, 1);
          expected = 'replaced';
        }
      }
      if (expected !== 'duplicate') list.push({ t: now, bytes });
      while (list.length > maxPerTag) list.shift();
      model.set(tagName, list);
      assert.equal(store.add(tagName, bytes), expected, `run ${run} step ${step}`);
      const since = now - rnd(30);
      const want = list.filter((p) => p.t >= since).map((p) => p.bytes);
      assert.deepEqual(store.list(tagName, since), want, `run ${run} step ${step}`);
    }
  }
});
