// Rate limiting for phones behind a shared address, and the per-tag bucket
// on the packet routes. The limiters run on an injected clock: nothing sleeps.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../src/app.js';
import { DEFAULTS } from '../src/config.js';
import { RateLimiter } from '../src/rateLimiter.js';
import { T0, getCells, getPackets, postPacket, tag, withServer } from './helpers.js';

// The limits a server gets when the environment sets none.
const DEFAULT_LIMITS = Object.freeze({
  ratePerSec: DEFAULTS.ratePerSec,
  rateBurst: DEFAULTS.rateBurst,
  tagRatePerSec: DEFAULTS.tagRatePerSec,
  tagRateBurst: DEFAULTS.tagRateBurst,
});

// Small deterministic generator, so a failure can be reproduced.
function random(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

// Every request time (ms) of streams that each repeat every `periodMs`,
// starting at `firstMs`, within [0, endMs).
function schedule(streams, endMs) {
  const times = [];
  for (const { firstMs, periodMs } of streams) {
    for (let t = firstMs; t < endMs; t += periodMs) times.push(t);
  }
  return times.sort((a, b) => a - b);
}

test('300 phones behind one address for a minute get no 429 with the default limits', () => {
  const clock = { t: T0 };
  const app = createApp({ now: () => clock.t });
  const rnd = random(1);
  // One phone: fetch every 5 s, publish every 9 s, crowd cells every 15 s,
  // crowd report, places and announcements every 60 s: about 0.43 per second.
  const periods = [5_000, 9_000, 15_000, 60_000, 60_000, 60_000];
  const streams = [];
  for (let phone = 0; phone < 300; phone++) {
    periods.forEach((periodMs, i) => {
      // The venue Wi-Fi comes back: every phone fetches at the same instant,
      // the rest of its requests start at a random point of their period.
      const firstMs = i === 0 ? 0 : Math.floor(rnd() * periodMs);
      streams.push({ firstMs, periodMs });
    });
  }
  const times = schedule(streams, 60_000);
  assert.ok(times.length > 300 * 0.4 * 60, `${times.length} requests`);
  let refused = 0;
  for (const ms of times) {
    clock.t = T0 + ms;
    if (!app.limiter.take('203.0.113.7').ok) refused += 1;
  }
  assert.equal(refused, 0);
});

test('one address far above the limit gets 429 with a Retry-After', () =>
  withServer(DEFAULT_LIMITS, async (s) => {
    // The whole burst of 600 at one instant passes, the next request does not.
    for (let i = 0; i < 600; i++) {
      assert.equal((await getCells(s.base, 0, 0, 1)).status, 200, `request ${i}`);
    }
    const res = await fetch(`${s.base}/v1/crowd/cells?row=0&col=0&radius=1`);
    assert.equal(res.status, 429);
    assert.equal(res.headers.get('retry-after'), '1');
    assert.deepEqual(await res.json(), { error: 'rate_limited' });
    // A second later only one second of refill (300) is available.
    s.advance(1_000);
    let passed = 0;
    while ((await getCells(s.base, 0, 0, 1)).status === 200) passed += 1;
    assert.equal(passed, 300);
  }));

test('Retry-After is the whole seconds until a token is back, for both buckets', () =>
  withServer({ ratePerSec: 0.5, rateBurst: 1, tagRatePerSec: 0.25, tagRateBurst: 1, trustProxy: true }, async (s) => {
    const from = (ip) => ({ 'X-Forwarded-For': ip });
    assert.equal((await getCells(s.base, 0, 0, 1, from('192.0.2.1'))).status, 200);
    let res = await fetch(`${s.base}/v1/crowd/cells?row=0&col=0&radius=1`, { headers: from('192.0.2.1') });
    assert.equal(res.status, 429);
    assert.equal(res.headers.get('retry-after'), '2', 'address: 1 token at 0.5/s');

    assert.equal((await getPackets(s.base, tag(1), undefined, from('192.0.2.2'))).status, 200);
    res = await fetch(`${s.base}/v1/groups/${tag(1)}/packets`, { headers: from('192.0.2.3') });
    assert.equal(res.status, 429);
    assert.equal(res.headers.get('retry-after'), '4', 'tag: 1 token at 0.25/s');
    assert.deepEqual(await res.json(), { error: 'rate_limited' });
    s.advance(1_500);
    res = await fetch(`${s.base}/v1/groups/${tag(1)}/packets`, { headers: from('192.0.2.4') });
    assert.equal(res.headers.get('retry-after'), '3', 'rounded up, counted from now');
    s.advance(2_500);
    assert.equal((await getPackets(s.base, tag(1), undefined, from('192.0.2.5'))).status, 200);
  }));

test('one tag above its limit gets 429 from any address; other tags and routes do not', () =>
  withServer({ ...DEFAULT_LIMITS, trustProxy: true }, async (s) => {
    let n = 0;
    // Every request from a new address, so no address bucket is ever empty.
    const fresh = () => ({ 'X-Forwarded-For': `10.0.${n >> 8}.${n++ & 255}` });
    const hot = tag(1);
    for (let i = 0; i < DEFAULTS.tagRateBurst; i++) {
      const status =
        i % 2 ? (await postPacket(s.base, hot, Buffer.from([i]), fresh())).status : (await getPackets(s.base, hot, undefined, fresh())).status;
      assert.equal(status, i % 2 ? 204 : 200, `request ${i}`);
    }
    const post = await postPacket(s.base, hot, Buffer.from('x'), fresh());
    assert.equal(post.status, 429);
    assert.equal(post.headers.get('retry-after'), '1');
    const get = await fetch(`${s.base}/v1/groups/${hot}/packets`, { headers: fresh() });
    assert.equal(get.status, 429);
    assert.equal(get.headers.get('retry-after'), '1');
    assert.equal(s.app.packets.list(hot, 0).length, DEFAULTS.tagRateBurst / 2, 'the refused POST was not stored');

    // Other tags and other routes, even from an address already used.
    const used = { 'X-Forwarded-For': '10.0.0.1' };
    assert.equal((await postPacket(s.base, tag(2), Buffer.from('y'), used)).status, 204);
    assert.equal((await getPackets(s.base, tag(2), undefined, used)).status, 200);
    assert.equal((await getCells(s.base, 0, 0, 1, used)).status, 200);
    assert.equal((await fetch(`${s.base}/v1/places`, { headers: used })).status, 200);

    // The tag refills at its own rate: one token every 1000/40 = 25 ms.
    s.advance(25);
    assert.equal((await getPackets(s.base, hot, undefined, fresh())).status, 200);
    assert.equal((await getPackets(s.base, hot, undefined, fresh())).status, 429);
  }));

test('requests without the key, or with a malformed tag, use no tag tokens', () =>
  withServer({ apiKey: 'test-key', tagRatePerSec: 1, tagRateBurst: 1 }, async (s) => {
    for (let i = 0; i < 5; i++) assert.equal((await getPackets(s.base, tag(1))).status, 401);
    assert.equal((await getPackets(s.base, 'NOT-A-TAG', undefined, { 'X-FF-Key': 'test-key' })).status, 400);
    assert.equal(s.app.tagLimiter.buckets.size, 0);
    assert.equal((await getPackets(s.base, tag(1), undefined, { 'X-FF-Key': 'test-key' })).status, 200);
  }));

test('a full group of 64 phones with bridges stays under the default tag limit', () => {
  const clock = { t: T0 };
  const app = createApp({ now: () => clock.t });
  const rnd = random(2);
  const streams = [];
  for (let phone = 0; phone < 64; phone++) {
    // Fetch every 5 s (all at once when the network comes back), publish every 9 s.
    streams.push({ firstMs: 0, periodMs: 5_000 });
    streams.push({ firstMs: Math.floor(rnd() * 9_000), periodMs: 9_000 });
  }
  // Three phones with signal bridge frames for this tag at the phone's own
  // ceiling for one tag, 2 per second, after a burst of 6.
  for (let bridge = 0; bridge < 3; bridge++) {
    for (let k = 0; k < 6; k++) streams.push({ firstMs: 0, periodMs: 60_000 });
    streams.push({ firstMs: 500, periodMs: 500 });
  }
  let refused = 0;
  for (const ms of schedule(streams, 60_000)) {
    clock.t = T0 + ms;
    if (!app.tagLimiter.take(tag(7)).ok) refused += 1;
  }
  assert.equal(refused, 0);
});

test('the tag table is capped and swept', async () => {
  const clock = { t: T0 };
  const limiter = new RateLimiter({ now: () => clock.t, ratePerSec: 40, burst: 120, maxClients: 3, keyOf: (t) => t });
  for (let i = 1; i <= 5; i++) assert.equal(limiter.take(tag(i)).ok, true);
  assert.equal(limiter.buckets.size, 3);
  assert.deepEqual([...limiter.buckets.keys()], [tag(3), tag(4), tag(5)], 'least recently seen dropped first');
  assert.equal(limiter.take('2001:db8::1').ok, true);
  assert.ok(limiter.buckets.has('2001:db8::1'), 'keys are used as they are');

  await withServer({ ...DEFAULT_LIMITS }, async (s) => {
    assert.equal(s.app.tagLimiter.maxClients, 100_000);
    for (let i = 1; i <= 50; i++) assert.equal((await getPackets(s.base, tag(i))).status, 200);
    assert.equal(s.app.tagLimiter.buckets.size, 50);
    // One token was taken from each; it is back after 25 ms.
    s.advance(24);
    s.app.sweep();
    assert.equal(s.app.tagLimiter.buckets.size, 50, 'not yet full, kept');
    s.advance(1);
    s.app.sweep();
    assert.equal(s.app.tagLimiter.buckets.size, 0);
  });
});
