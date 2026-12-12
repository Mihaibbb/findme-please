// Rate limiting for phones behind a shared address, with the default limits.
// The limiter runs on an injected clock: nothing sleeps. The request streams
// and the seeded generator follow pull request #9 by the colleague.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../src/app.js';
import { DEFAULTS, loadConfig } from '../src/config.js';
import { RateLimiter } from '../src/rateLimiter.js';
import { T0, getCells, withServer } from './helpers.js';

// The limits a server gets when the environment sets none.
const DEFAULT_LIMITS = Object.freeze({ ratePerSec: DEFAULTS.ratePerSec, rateBurst: DEFAULTS.rateBurst });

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

// One phone: fetch every 5 s, publish every 9 s, crowd cells every 15 s,
// crowd report, places and announcements every 60 s: about 0.43 per second
// (docs/DECISIONS.md 54). The first fetch of every phone is at the same
// instant (the venue Wi-Fi comes back); the rest start at a random point of
// their period.
function phoneStreams(phones, seed) {
  const rnd = random(seed);
  const periods = [5_000, 9_000, 15_000, 60_000, 60_000, 60_000];
  const streams = [];
  for (let phone = 0; phone < phones; phone++) {
    periods.forEach((periodMs, i) => {
      streams.push({ firstMs: i === 0 ? 0 : Math.floor(rnd() * periodMs), periodMs });
    });
  }
  return streams;
}

test('the defaults serve about 300 phones behind one address', () => {
  assert.equal(DEFAULTS.ratePerSec, 130);
  assert.equal(DEFAULTS.rateBurst, 400);
  assert.equal(loadConfig({}).ratePerSec, 130);
  assert.equal(loadConfig({}).rateBurst, 400);
  // 300 phones x 0.43 requests per second = 129 per second.
  assert.ok(300 * (26 / 60) <= DEFAULTS.ratePerSec);
  // The burst is 2 to 3 seconds of the rate, and holds every phone's first
  // fetch at the same instant plus a minute of everything else.
  assert.ok(DEFAULTS.rateBurst >= 2 * DEFAULTS.ratePerSec && DEFAULTS.rateBurst <= 3.1 * DEFAULTS.ratePerSec);
});

test('the rate and the burst can be set by the environment', async () => {
  const config = loadConfig({ FF_RATE_PER_SEC: '5', FF_RATE_BURST: '8' });
  assert.equal(config.ratePerSec, 5);
  assert.equal(config.rateBurst, 8);
  await withServer({ ratePerSec: config.ratePerSec, rateBurst: config.rateBurst }, async (s) => {
    for (let i = 0; i < 8; i++) assert.equal((await getCells(s.base, 0, 0, 1)).status, 200);
    assert.equal((await getCells(s.base, 0, 0, 1)).status, 429);
  });
});

test('a burst from one address at the old limit (60) passes, and so does 20 per second for a minute', async () => {
  await withServer(DEFAULT_LIMITS, async (s) => {
    for (let i = 0; i < 60; i++) assert.equal((await getCells(s.base, 0, 0, 1)).status, 200, `request ${i}`);
  });
  const clock = { t: T0 };
  const limiter = new RateLimiter({ now: () => clock.t, ratePerSec: DEFAULTS.ratePerSec, burst: DEFAULTS.rateBurst });
  for (let i = 0; i < 60; i++) assert.equal(limiter.take('203.0.113.7').ok, true);
  for (let ms = 0; ms < 60_000; ms += 50) {
    clock.t = T0 + ms;
    assert.equal(limiter.take('203.0.113.7').ok, true, `at ${ms} ms`);
  }
});

test('300 phones behind one address for a minute get no 429 with the default limits', () => {
  const clock = { t: T0 };
  const app = createApp({ now: () => clock.t });
  const times = schedule(phoneStreams(300, 1), 60_000);
  assert.ok(times.length > 300 * 0.4 * 60, `${times.length} requests`);
  let refused = 0;
  for (const ms of times) {
    clock.t = T0 + ms;
    if (!app.limiter.take('203.0.113.7').ok) refused += 1;
  }
  assert.equal(refused, 0);
});

test('more phones than the limit serves get 429 on a shared address', () => {
  // 1000 phones make about 430 requests per second: more than 130 per second,
  // so the limit is a limit and not a formality.
  const clock = { t: T0 };
  const app = createApp({ now: () => clock.t });
  let refused = 0;
  for (const ms of schedule(phoneStreams(1000, 3), 60_000)) {
    clock.t = T0 + ms;
    if (!app.limiter.take('203.0.113.7').ok) refused += 1;
  }
  assert.ok(refused > 0);
});

test('one address far above the limit gets 429 with a Retry-After', () =>
  withServer(DEFAULT_LIMITS, async (s) => {
    // The whole burst passes at one instant, the next request does not.
    for (let i = 0; i < DEFAULTS.rateBurst; i++) {
      assert.equal((await getCells(s.base, 0, 0, 1)).status, 200, `request ${i}`);
    }
    const res = await fetch(`${s.base}/v1/crowd/cells?row=0&col=0&radius=1`);
    assert.equal(res.status, 429);
    assert.equal(res.headers.get('retry-after'), '1');
    assert.deepEqual(await res.json(), { error: 'rate_limited' });
    // A second later only one second of refill is available.
    s.advance(1_000);
    let passed = 0;
    while ((await getCells(s.base, 0, 0, 1)).status === 200) passed += 1;
    assert.equal(passed, DEFAULTS.ratePerSec);
  }));

test('a flood from one address does not use the tokens of another', () =>
  withServer({ ...DEFAULT_LIMITS, trustProxy: true }, async (s) => {
    const from = (ip) => ({ 'X-Forwarded-For': ip });
    for (let i = 0; i < DEFAULTS.rateBurst; i++) await getCells(s.base, 0, 0, 1, from('198.51.100.1'));
    assert.equal((await getCells(s.base, 0, 0, 1, from('198.51.100.1'))).status, 429);
    assert.equal((await getCells(s.base, 0, 0, 1, from('198.51.100.2'))).status, 200);
  }));
