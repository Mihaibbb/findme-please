// What the "stored once per group" lookup keys cost and what they guarantee:
// a key is a 16-byte hash whatever the packet's length, different packets do
// not share one in practice, and if they did the later one is dropped.
// Memory at the caps: backend/README.md, "What it stores".

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import v8 from 'node:v8';
import vm from 'node:vm';
import { PacketStore } from '../src/packetStore.js';
import { T0 } from './helpers.js';

const key = (bytes) => PacketStore.key(Buffer.from(bytes));

test('a key is 16 bytes whatever the length of the packet, and ignores only the bridged flag', () => {
  for (const length of [1, 2, 41, 64, 65, 255, 256]) {
    const p = randomBytes(length);
    p[0] = 0x10;
    assert.equal(key(p).length, 16);
    const bridged = Buffer.from(p);
    bridged[0] |= 0x01;
    assert.equal(key(bridged), key(p), `length ${length}`);
    if (length > 1) {
      const other = Buffer.from(p);
      other[1] ^= 0x80;
      assert.notEqual(key(other), key(p));
    }
  }
  const flags = Buffer.from([0x10, 7, 7]);
  assert.notEqual(key(Buffer.from([0x12, 7, 7])), key(flags), 'another flag bit is another packet');
});

test('different packets get different keys: random packets, single-bit changes, lengths', () => {
  const seen = new Map();
  const remember = (bytes) => {
    const k = key(bytes);
    const was = seen.get(k);
    // Only bit 0 of the first byte may be ignored.
    if (was !== undefined) {
      const a = Buffer.from(was);
      const b = Buffer.from(bytes);
      a[0] &= 0xfe;
      b[0] &= 0xfe;
      assert.ok(a.equals(b), `collision: ${was.toString('hex')} and ${Buffer.from(bytes).toString('hex')}`);
    }
    seen.set(k, Buffer.from(bytes));
  };
  for (let i = 0; i < 50_000; i++) remember(randomBytes(1 + (i % 256)));
  // Every single-bit change of a 41-byte frame, and of a 256-byte one.
  for (const length of [41, 256]) {
    const base = randomBytes(length);
    remember(base);
    for (let bit = 0; bit < length * 8; bit++) {
      const p = Buffer.from(base);
      p[bit >> 3] ^= 1 << (bit & 7);
      remember(p);
    }
  }
  // The same bytes with zeros appended, and a prefix of a packet.
  const base = randomBytes(40);
  for (let n = 1; n < 40; n++) {
    remember(base.subarray(0, n));
    remember(Buffer.concat([base, Buffer.alloc(n)]));
  }
  assert.ok(seen.size > 50_000);
});

test('if two different packets ever shared a key, the later one is dropped and nothing else breaks', () => {
  // A store whose hash is constant: every packet of a tag collides.
  class Colliding extends PacketStore {
    static key() {
      return '0123456789abcdef';
    }
  }
  const store = new Colliding({ now: () => T0 });
  const a = Buffer.from([0x10, 1, 1, 1]);
  const b = Buffer.from([0x10, 2, 2, 2]);
  assert.equal(store.add('t', a), 'stored');
  assert.equal(store.add('t', b), 'duplicate', 'a different packet with the same key is dropped');
  assert.equal(store.add('t', Buffer.from([0x11, 2, 2, 2])), 'duplicate', 'also when it carries the bridged flag');
  assert.deepEqual(store.list('t', 0), [a]);
  // The stored packet is still recognised as itself, and a bridged copy of it
  // is replaced by its own copy as before.
  assert.equal(store.add('t', Buffer.from([0x11, 1, 1, 1])), 'duplicate');
  const bridged = Buffer.from([0x11, 5, 5, 5]);
  const other = new Colliding({ now: () => T0 });
  assert.equal(other.add('t', bridged), 'stored');
  assert.equal(other.add('t', Buffer.from([0x10, 9, 9, 9])), 'duplicate', 'a colliding packet never replaces a bridged copy');
  assert.equal(other.add('t', Buffer.from([0x10, 5, 5, 5])), 'replaced');
  assert.deepEqual(other.list('t', 0), [Buffer.from([0x10, 5, 5, 5])]);
  // The same key under another tag is another packet.
  assert.equal(store.add('u', b), 'stored');
});

// Heap in use, in bytes, after a full collection.
const gc = (() => {
  v8.setFlagsFromString('--expose-gc');
  return vm.runInNewContext('gc');
})();
function heapUsed() {
  gc();
  gc();
  return process.memoryUsage().heapUsed;
}

// The caps are 5000 tags x 500 packets. This fills 20 tags with the most
// expensive packet sizes and extrapolates linearly (the store keeps no state
// that grows faster than the number of packets).
function heapPerPacket(length, { bridgedFirst }) {
  const tags = 20;
  const store = new PacketStore({ now: () => T0 });
  const before = heapUsed();
  let packets = 0;
  for (let tag = 0; tag < tags; tag++) {
    for (let i = 0; i < store.maxPerTag; i++) {
      const p = randomBytes(length);
      p[0] = 0x10;
      if (bridgedFirst) {
        p[0] |= 0x01;
        store.add(`tag${tag}`, p);
        p[0] &= 0xfe;
      }
      store.add(`tag${tag}`, p);
      packets++;
    }
  }
  const after = heapUsed();
  assert.equal(store.packetCount, packets);
  return { perPacket: (after - before) / packets, store };
}

test('memory at the caps stays under a bound that fits the heap limit of the hosted container', () => {
  // docker-compose.yml sets --max-old-space-size=1536 MB. With every cap full
  // (5000 x 500 = 2,500,000 packets) the heap has to stay at 80 % of that at
  // most, so one packet may cost 1536 MB x 0.8 / 2.5M = 515 bytes of heap.
  const bound = (1536 * 1024 * 1024 * 0.8) / (5000 * 500);
  for (const [length, bridgedFirst] of [[64, false], [256, false], [256, true], [41, true]]) {
    const { perPacket, store } = heapPerPacket(length, { bridgedFirst });
    assert.ok(perPacket < bound, `${length} bytes, bridged first ${bridgedFirst}: ${perPacket.toFixed(0)} bytes of heap per packet, bound ${bound.toFixed(0)}`);
    assert.equal(store.tags.size, 20);
  }
});

test('the key costs the same for a 256-byte packet as for a 65-byte one', () => {
  // Heap, not external memory: a key as long as the packet would add about 190 bytes.
  const small = heapPerPacket(65, { bridgedFirst: false }).perPacket;
  const large = heapPerPacket(256, { bridgedFirst: false }).perPacket;
  assert.ok(Math.abs(large - small) < 100, `65 bytes: ${small.toFixed(0)}, 256 bytes: ${large.toFixed(0)}`);
});
