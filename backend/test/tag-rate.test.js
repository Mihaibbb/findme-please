// The per-(address, tag) bucket on POST of a packet (README, "Rate limiting",
// row "tag flush"): an address cannot flush a group's packets out of the
// store, and a group behind one address is never refused. The clock is
// injected: nothing sleeps.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../src/app.js';
import { DEFAULTS, loadConfig } from '../src/config.js';
import { RateLimiter } from '../src/rateLimiter.js';
import { T0, getPackets, postPacket, startServer, tag, withServer } from './helpers.js';

const DEFAULT_LIMITS = Object.freeze({
  ratePerSec: DEFAULTS.ratePerSec,
  rateBurst: DEFAULTS.rateBurst,
  tagRatePerSec: DEFAULTS.tagRatePerSec,
  tagRateBurst: DEFAULTS.tagRateBurst,
});

let serial = 0;
// A packet that is new to its group: flags byte (bit 0 = bridged), a counter, filler.
function packet(id, { bridged = false } = {}) {
  const bytes = Buffer.alloc(41, 7);
  bytes[0] = bridged ? 1 : 0;
  bytes.writeUInt32BE(id, 1);
  return bytes;
}
const junk = () => packet(0x1000000 + serial++);
const idOf = (b) => b.readUInt32BE(1);

test('the defaults and the environment names', () => {
  assert.equal(DEFAULTS.tagRatePerSec, 10);
  assert.equal(DEFAULTS.tagRateBurst, 40);
  assert.equal(loadConfig({}).tagRatePerSec, 10);
  const c = loadConfig({ FF_TAG_RATE_PER_SEC: '3', FF_TAG_RATE_BURST: '5' });
  assert.equal(c.tagRatePerSec, 3);
  assert.equal(c.tagRateBurst, 5);
  // 20 phones, each publishing every 7 s: 20 / 7 = 2.86 new packets per
  // second; the limit has at least 3 times that.
  assert.ok(DEFAULTS.tagRatePerSec >= 3 * (20 / 7));
  // A flood of 10 per second needs 50 s to push out 500 packets (fetch: 5 s).
  assert.ok(500 / DEFAULTS.tagRatePerSec >= 3 * 15);
});

test('an honest group of 20 phones behind one address is never refused for 120 s', async () => {
  const s = await startServer(DEFAULT_LIMITS);
  try {
    const t = tag(0x31);
    const phones = 20;
    // Events: own publish every 7 s per phone; every other phone bridges a
    // friend's position at most once per 10 s, here as the bridged copy of
    // the friend's latest packet, sent right before or after the original.
    const events = [];
    let id = 1;
    for (let p = 0; p < phones; p++) {
      const offset = (p * 7000) / phones;
      for (let k = 0; offset + k * 7000 < 120_000; k++) {
        const at = offset + k * 7000;
        const mine = id++;
        const first = k % 2 === 0; // the original first, or a bridged copy first
        events.push({ at: at + (first ? 0 : 50), bytes: packet(mine) });
        for (let b = 0; b < phones; b++) {
          if (b === p) continue;
          // Phone b bridges every second packet of p (one per 10 s at most).
          if ((k + b) % 2 === 0) events.push({ at: at + (first ? 40 : 0) + b, bytes: packet(mine, { bridged: true }) });
        }
      }
    }
    events.sort((a, b) => a.at - b.at);
    assert.ok(events.length > 3000, `${events.length} posts`);
    for (const e of events) {
      s.clock.t = T0 + e.at;
      const res = await postPacket(s.base, t, e.bytes);
      assert.equal(res.status, 204, `at ${e.at} ms`);
    }
  } finally {
    await s.close();
  }
});

test('one address flooding one tag gets 429 and cannot push a member out of the group (600 s)', async () => {
  const s = await startServer({ ...DEFAULT_LIMITS, trustProxy: true });
  const attacker = { 'X-Forwarded-For': '198.51.100.1' };
  const member = { 'X-Forwarded-For': '203.0.113.9' };
  try {
    const t = tag(0x32);
    const seen = new Set();
    let lastNow = null;
    let refused = 0;
    let accepted = 0;
    let friendId = 0;
    const published = [];
    for (let ms = 0; ms < 600_000; ms += 100) {
      s.clock.t = T0 + ms;
      // The attacker posts at the per-address limit: 13 per 100 ms = 130/s.
      for (let i = 0; i < 13; i++) {
        const res = await postPacket(s.base, t, junk(), attacker);
        if (res.status === 204) accepted++;
        else {
          assert.equal(res.status, 429);
          refused++;
        }
      }
      if (ms % 9000 === 0) {
        const p = packet(++friendId);
        const res = await postPacket(s.base, t, p, member);
        assert.equal(res.status, 204, `friend at ${ms} ms`);
        published.push({ id: friendId, at: ms });
      }
      if (ms % 5000 === 0) {
        const since = lastNow === null ? 0 : lastNow - 5000;
        const { body } = await getPackets(s.base, t, since, member);
        lastNow = body.now;
        for (const p of body.packets) seen.add(idOf(Buffer.from(p, 'base64')));
      }
    }
    // The member sees every position the friend published (the last one may
    // be after the last fetch).
    for (const p of published.filter((x) => x.at <= 595_000)) assert.ok(seen.has(p.id), `position ${p.id} at ${p.at} ms`);
    // Held to the limit: the burst plus 10 per second, nothing more.
    const cap = DEFAULTS.tagRateBurst + DEFAULTS.tagRatePerSec * 600;
    assert.ok(accepted <= cap, `${accepted} accepted`);
    assert.ok(accepted >= cap * 0.9, `${accepted} accepted`);
    assert.ok(refused > 70_000, `${refused} refused`);
  } finally {
    await s.close();
  }
});

test('the refusal carries Retry-After, and duplicates and replacements are not charged', () =>
  withServer({ ...DEFAULT_LIMITS, tagRateBurst: 3 }, async (s) => {
    const t = tag(0x33);
    for (let i = 1; i <= 3; i++) assert.equal((await postPacket(s.base, t, packet(i))).status, 204);
    const res = await postPacket(s.base, t, packet(4));
    assert.equal(res.status, 429);
    assert.equal(res.headers.get('retry-after'), '1');
    assert.deepEqual(await res.json(), { error: 'rate_limited' });
    // Copies of what is stored, and the sender's copy of a bridged one: free.
    assert.equal((await postPacket(s.base, t, packet(1))).status, 204);
    assert.equal((await postPacket(s.base, t, packet(1, { bridged: true }))).status, 204);
    s.advance(1000);
    assert.equal((await postPacket(s.base, t, packet(5, { bridged: true }))).status, 204);
    assert.equal((await postPacket(s.base, t, packet(5))).status, 204);
    const list = (await getPackets(s.base, t, 0)).body.packets.map((p) => idOf(Buffer.from(p, 'base64')));
    assert.deepEqual(list.sort(), [1, 2, 3, 5]);
  }));

test('the same address can still post to other tags, and read the flooded one', () =>
  withServer({ ...DEFAULT_LIMITS, tagRateBurst: 2 }, async (s) => {
    const flooded = tag(0x34);
    for (let i = 0; i < 20; i++) await postPacket(s.base, flooded, junk());
    assert.equal((await postPacket(s.base, flooded, junk())).status, 429);
    for (let g = 0; g < 300; g++) {
      assert.equal((await postPacket(s.base, tag(0x1000 + g), junk())).status, 204, `group ${g}`);
    }
    // GET is not limited by the tag bucket.
    for (let i = 0; i < 20; i++) assert.equal((await getPackets(s.base, flooded, 0)).status, 200);
  }));

test('300 phones in 15 groups behind one address, at real cadence, are never refused for 60 s', () => {
  const clock = { t: T0 };
  const app = createApp({ now: () => clock.t });
  let refused = 0;
  const posts = [];
  for (let p = 0; p < 300; p++) {
    const offset = Math.floor((p * 7000) / 300);
    for (let at = offset; at < 60_000; at += 7000) posts.push({ at, group: p % 15, id: p * 100 + (at - offset) / 7000 });
  }
  posts.sort((a, b) => a.at - b.at);
  for (const e of posts) {
    clock.t = T0 + e.at;
    if (!app.limiter.take('203.0.113.7').ok) refused++;
    const out = app.packets.add(tag(e.group), packet(e.id), () => app.tagLimiter.take(`203.0.113.7|${tag(e.group)}`).ok);
    if (out === 'refused') refused++;
  }
  assert.equal(refused, 0);
});

test('the (address, tag) buckets stay bounded under 100,000 distinct pairs and more', () => {
  const clock = { t: T0 };
  const app = createApp({ now: () => clock.t });
  assert.equal(app.tagLimiter.maxClients, 100_000);
  for (let i = 0; i < 250_000; i++) {
    app.tagLimiter.take(`10.${(i >> 16) & 255}.${(i >> 8) & 255}.${i & 255}|${tag(i % 977)}`);
  }
  assert.ok(app.tagLimiter.buckets.size <= 100_000);
  // A bucket that has refilled is forgotten by the sweep.
  clock.t += 60_000;
  app.sweep();
  assert.equal(app.tagLimiter.buckets.size, 0);
});

test('an IPv6 client is limited as its /64 for every tag', () => {
  const l = new RateLimiter({ now: () => T0, ratePerSec: 1, burst: 1 });
  const key = (a, t) => `${a}|${t}`;
  assert.equal(l.take(key('2001:db8:1:2::/64', 'aa')).ok, true);
  assert.equal(l.take(key('2001:db8:1:2::/64', 'aa')).ok, false);
  assert.equal(l.take(key('2001:db8:1:2::/64', 'bb')).ok, true);
});
