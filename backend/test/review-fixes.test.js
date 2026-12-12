// Tests for the findings of the independent security review.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { CrowdStore } from '../src/crowdStore.js';
import { PacketStore } from '../src/packetStore.js';
import { RateLimiter, rateKey } from '../src/rateLimiter.js';
import { signAnnouncement, deriveCredentials } from '../src/organizer.js';
import { T0, TEST_CODE, ORGANIZER_CONFIG, tag, token, withServer, getJson, putPlace, deletePlace, postAnnouncement, postReports, getCells } from './helpers.js';

// --- A: total does not reveal cells below the minimum ---

test('A: overlapping radius-1 squares can no longer be solved for a hidden cell', () => {
  const clock = { t: T0 };
  const crowd = new CrowdStore({ now: () => clock.t });
  const MIN = 3;
  crowd.report('a'.repeat(32), 100, 205); // one phone alone: must stay hidden
  for (let n = 1; n <= 4; n++) crowd.report(token(n), 100, 200);
  const R = 10;
  const sums = new Map();
  for (let r = 100 - R - 1; r <= 100 + R + 1; r++) {
    for (let c = 200 - R - 1; c <= 200 + R + 1; c++) sums.set(`${r}:${c}`, crowd.query(r, c, 1, MIN).total);
  }
  // The reviewer's inversion of the 3x3 box sums, starting from the corner.
  const x = new Map();
  const get = (r, c) => x.get(`${r}:${c}`) ?? 0;
  for (let r = 100 - R - 2; r <= 100 + R + 2; r++) {
    for (let c = 200 - R - 2; c <= 200 + R + 2; c++) {
      const s = sums.get(`${r - 1}:${c - 1}`);
      if (s === undefined) continue;
      let acc = 0;
      for (let i = r - 2; i <= r; i++) for (let j = c - 2; j <= c; j++) if (!(i === r && j === c)) acc += get(i, j);
      x.set(`${r}:${c}`, s - acc);
    }
  }
  const recovered = Object.fromEntries([...x].filter(([, v]) => v !== 0));
  assert.deepEqual(recovered, { '100:200': 4 }, 'only the visible cell comes out; 100:205 does not');
});

test('A: total equals the sum of the returned counts', () =>
  withServer({ minCount: 3 }, async (s) => {
    const reports = [];
    for (let i = 0; i < 5; i++) reports.push({ cell: '1:1', token: token(100 + i) });
    for (let i = 0; i < 3; i++) reports.push({ cell: '2:2', token: token(200 + i) });
    reports.push({ cell: '1:2', token: token(300) }, { cell: '2:1', token: token(301) }, { cell: '0:0', token: token(302) });
    assert.equal((await postReports(s.base, reports)).status, 204);
    const { body } = await getCells(s.base, 1, 1, 1);
    assert.equal(body.total, body.cells.reduce((n, c) => n + c.count, 0));
    assert.equal(body.total, 8);
    // Only hidden cells in the square: nothing visible, total 0.
    const quiet = (await getCells(s.base, 1, 2, 0 + 1)).body;
    assert.equal(quiet.total, quiet.cells.reduce((n, c) => n + c.count, 0));
    assert.equal((await getCells(s.base, 100, 100, 1)).body.total, 0);
  }));

// --- B: IPv6 /64 and IPv4-mapped rate limiting ---

test('B: addresses in one /64 share a bucket, other /64s and IPv4 do not', () => {
  const clock = { t: T0 };
  const limiter = new RateLimiter({ now: () => clock.t, ratePerSec: 1, burst: 1 });
  assert.equal(limiter.take('2001:db8:1:2::1').ok, true);
  assert.equal(limiter.take('2001:db8:1:2:ffff:ffff:ffff:ffff').ok, false, 'same /64');
  assert.equal(limiter.take('2001:0db8:0001:0002:aaaa::5').ok, false, 'same /64, long form');
  assert.equal(limiter.take('2001:db8:1:3::1').ok, true, 'different /64');
  assert.equal(limiter.take('2001:db8:1:2::1%eth0').ok, false, 'zone ID ignored');
  assert.equal(limiter.take('1.2.3.4').ok, true);
  assert.equal(limiter.take('::ffff:1.2.3.4').ok, false, 'IPv4-mapped shares with IPv4');
  assert.equal(limiter.take('::ffff:102:304').ok, false, 'IPv4-mapped in hex form');
  assert.equal(limiter.take('1.2.3.5').ok, true);
  assert.equal(limiter.buckets.size, 4);
});

test('B: rateKey folds, truncates, and survives garbage', () => {
  assert.equal(rateKey('1.2.3.4'), '1.2.3.4');
  assert.equal(rateKey('::ffff:1.2.3.4'), '1.2.3.4');
  assert.equal(rateKey('::FFFF:1.2.3.4'), '1.2.3.4');
  assert.equal(rateKey('fe80::1%eth0'), rateKey('fe80::2'));
  assert.notEqual(rateKey('::1'), rateKey('::1:0:0:0:1'));
  assert.equal(rateKey('::'), rateKey('0:0:0:0:ffff::'));
  for (const junk of ['', 'unknown', ':::', '1:2:3', 'zz::1', '1.2.3', '%', '%eth0', '::ffff:999.1.1.1', 'a'.repeat(1000), ':'.repeat(50), undefined, null, 5]) {
    assert.doesNotThrow(() => rateKey(junk), String(junk));
  }
  assert.equal(rateKey('unknown'), 'unknown', 'unparseable input is used as it is');
  assert.equal(rateKey(':::'), ':::');
  const limiter = new RateLimiter({ ratePerSec: 1, burst: 1 });
  assert.doesNotThrow(() => limiter.take('%%::garbage'));
});

test('B: the HTTP layer limits by /64 behind a trusted proxy', () =>
  withServer({ ratePerSec: 1, rateBurst: 1, trustProxy: true }, async (s) => {
    const get = (ip) => getCells(s.base, 0, 0, 1, { 'X-Forwarded-For': ip });
    assert.equal((await get('2001:db8:9:9::1')).status, 200);
    assert.equal((await get('2001:db8:9:9:1234::7')).status, 429);
    assert.equal((await get('2001:db8:9:a::1')).status, 200);
  }));

// --- C: packet store ---

test('C: the per-tag cap is 500 and a response can hold all of it', () => {
  const store = new PacketStore({ now: () => T0 });
  assert.equal(store.maxPerTag, 500);
  assert.equal(store.maxPerResponse, 500);
  // Distinct packets: the same bytes twice are stored once.
  for (let i = 0; i < 600; i++) store.add('t', Buffer.from([0, i >> 8, i & 255]));
  assert.equal(store.tags.get('t').entries.length, 500);
  assert.equal(store.list('t', 0).length, 500);
});

test('C: a stored packet has its own exactly-sized backing store', () => {
  const store = new PacketStore({ now: () => T0 });
  const pool = Buffer.alloc(1024, 7); // a request body is a slice of something larger
  store.add('t', pool.subarray(10, 20));
  store.add('t', pool.subarray(20, 276 - 20));
  const [a, b] = store.tags.get('t').entries.map((p) => p.data);
  for (const buf of [a, b]) {
    assert.equal(buf.byteOffset, 0);
    assert.equal(buf.buffer.byteLength, buf.length, 'the ArrayBuffer is exactly the packet');
  }
  assert.notEqual(a.buffer, b.buffer);
  assert.notEqual(a.buffer, pool.buffer);
  assert.deepEqual([...a], Array(10).fill(7));
  pool.fill(0);
  assert.deepEqual([...store.list('t', 0)[0]], Array(10).fill(7), 'a copy, not a view');
});

// --- D: failed saves and corrupt files ---

const STAGE = { name: 'Main Stage', category: 'stage', lat: 44.4268, lon: 26.1025, radiusM: 80, cells: ['10:20'] };
const BAR = { name: 'Bar', category: 'bar', lat: 44.427, lon: 26.103, radiusM: 30, cells: ['11:20'] };

function tempFile() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ff-backend-'));
  return { dir, file: path.join(dir, 'data.json'), cleanup: () => fs.rmSync(dir, { recursive: true, force: true }) };
}

// A directory where the temporary file would go makes every save fail
// without touching the data file.
function breakSaves(tmp) {
  fs.mkdirSync(path.join(tmp.dir, `.data.json.${process.pid}.tmp`));
}

test('D: a failed save answers 500 storage and keeps the previous state in memory and on disk', async () => {
  const tmp = tempFile();
  const { privateKey } = deriveCredentials(TEST_CODE);
  const sign = (id) =>
    signAnnouncement({ privateKey, id: Buffer.from(id, 'hex'), issuedAt: T0 / 1000, validMinutes: 60, kind: 0, text: `Notice ${id}` });
  try {
    await withServer(
      { ...ORGANIZER_CONFIG, dataFile: tmp.file },
      async (s) => {
        assert.equal((await putPlace(s.base, 'aaaaaaaaaaaaaaaa', STAGE)).status, 204);
        assert.equal((await postAnnouncement(s.base, sign('0000000000000001'))).status, 204);
        const onDisk = fs.readFileSync(tmp.file, 'utf8');
        const places = (await getJson(s.base, '/v1/places')).body.places;
        const anns = (await getJson(s.base, '/v1/announcements')).body.announcements;
        breakSaves(tmp);

        let res = await putPlace(s.base, 'bbbbbbbbbbbbbbbb', BAR);
        assert.equal(res.status, 500);
        assert.deepEqual(await res.json(), { error: 'storage' });
        res = await putPlace(s.base, 'aaaaaaaaaaaaaaaa', { ...STAGE, name: 'Renamed' });
        assert.equal(res.status, 500);
        res = await deletePlace(s.base, 'aaaaaaaaaaaaaaaa');
        assert.equal(res.status, 500);
        assert.deepEqual(await res.json(), { error: 'storage' });
        res = await postAnnouncement(s.base, sign('0000000000000002'));
        assert.equal(res.status, 500);
        assert.deepEqual(await res.json(), { error: 'storage' });

        assert.deepEqual((await getJson(s.base, '/v1/places')).body.places, places);
        assert.deepEqual((await getJson(s.base, '/v1/announcements')).body.announcements, anns);
        assert.equal(fs.readFileSync(tmp.file, 'utf8'), onDisk);

        // Once saving works again, changes go through and the state matches the disk.
        fs.rmdirSync(path.join(tmp.dir, `.data.json.${process.pid}.tmp`));
        assert.equal((await putPlace(s.base, 'bbbbbbbbbbbbbbbb', BAR)).status, 204);
        assert.deepEqual(JSON.parse(fs.readFileSync(tmp.file, 'utf8')).places.map((p) => p.id).sort(), ['aaaaaaaaaaaaaaaa', 'bbbbbbbbbbbbbbbb']);
      },
      { log: () => {} },
    );
  } finally {
    tmp.cleanup();
  }
});

test('D: a failed announcement save also restores one evicted at the cap', async () => {
  const tmp = tempFile();
  const { privateKey } = deriveCredentials(TEST_CODE);
  try {
    await withServer(
      { ...ORGANIZER_CONFIG, dataFile: tmp.file },
      async (s) => {
        const sign = (n, issuedAt) =>
          signAnnouncement({ privateKey, id: Buffer.from(n.toString(16).padStart(16, '0'), 'hex'), issuedAt, validMinutes: 600, kind: 0, text: 'x' });
        for (let n = 1; n <= 50; n++) s.app.announcements.add(await verified(sign(n, T0 / 1000 - 1000 + n)));
        const before = s.app.announcements.list().map((a) => a.id);
        breakSaves(tmp);
        assert.equal((await postAnnouncement(s.base, sign(99, T0 / 1000))).status, 500);
        assert.deepEqual(s.app.announcements.list().map((a) => a.id), before, 'the evicted one is back, the new one is not stored');
      },
      { log: () => {} },
    );
  } finally {
    tmp.cleanup();
  }
});

async function verified(parts) {
  const { verifyAnnouncement, publicKeyFromHex } = await import('../src/organizer.js');
  return verifyAnnouncement(parts, publicKeyFromHex(ORGANIZER_CONFIG.organizerPubkey), T0);
}

test('D: a corrupt data file is renamed, kept, and not overwritten', async () => {
  const tmp = tempFile();
  try {
    const content = '{not json, but worth keeping';
    fs.writeFileSync(tmp.file, content);
    const logs = [];
    await withServer(
      { ...ORGANIZER_CONFIG, dataFile: tmp.file },
      async (s) => {
        assert.deepEqual((await getJson(s.base, '/v1/places')).body.places, []);
        assert.equal(fs.existsSync(tmp.file), false, 'the corrupt file is no longer at the data path');
        assert.equal((await putPlace(s.base, 'aaaaaaaaaaaaaaaa', STAGE)).status, 204);
      },
      { log: (line) => logs.push(line) },
    );
    const kept = fs.readdirSync(tmp.dir).filter((f) => f.startsWith('data.json.corrupt-'));
    assert.deepEqual(kept, [`data.json.corrupt-${T0}`]);
    assert.equal(fs.readFileSync(path.join(tmp.dir, kept[0]), 'utf8'), content);
    assert.equal(JSON.parse(fs.readFileSync(tmp.file, 'utf8')).places.length, 1);
    assert.equal(logs.length, 1);
    assert.ok(!logs[0].includes('worth keeping'), 'the line names no contents');
    assert.ok(logs[0].includes(`data.json.corrupt-${T0}`));
  } finally {
    tmp.cleanup();
  }
});
