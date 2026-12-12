import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  TEST_TOKEN,
  ORGANIZER_CONFIG,
  withServer,
  token,
  tag,
  postReports,
  postPacket,
  getJson,
  putPlace,
  deletePlace,
  postAnnouncement,
} from './helpers.js';
import { deriveCredentials, signAnnouncement } from '../src/organizer.js';

const ID = 'a1b2c3d4e5f60718';
const STAGE = Object.freeze({ name: 'Main Stage', category: 'stage', lat: 44.4268, lon: 26.1025, radiusM: 80, cells: ['10:20', '10:21'] });

function placeId(n) {
  return n.toString(16).padStart(16, '0');
}

test('organizer routes need the right X-FF-Organizer token', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    const wrong = [
      {},
      { 'X-FF-Organizer': '' },
      { 'X-FF-Organizer': 'x' },
      { 'X-FF-Organizer': TEST_TOKEN.slice(0, 63) },
      { 'X-FF-Organizer': `${TEST_TOKEN}0` },
      { 'X-FF-Organizer': TEST_TOKEN.toUpperCase() },
      { 'X-FF-Organizer': `${TEST_TOKEN.slice(0, 63)}${TEST_TOKEN[63] === '0' ? '1' : '0'}` },
    ];
    for (const headers of wrong) {
      const put = await putPlace(s.base, ID, STAGE, headers);
      assert.equal(put.status, 403, JSON.stringify(headers));
      assert.deepEqual(await put.json(), { error: 'forbidden' });
      assert.equal((await deletePlace(s.base, ID, headers)).status, 403);
      assert.equal((await getJson(s.base, '/v1/stats', headers)).status, 403);
    }
    assert.equal(s.app.places.size, 0);
    assert.equal((await putPlace(s.base, ID, STAGE)).status, 204);
    assert.equal((await getJson(s.base, '/v1/stats', { 'X-FF-Organizer': TEST_TOKEN })).status, 200);
    // Reading places is public.
    assert.equal((await getJson(s.base, '/v1/places')).body.places.length, 1);
  }));

test('organizer routes are disabled when the token is not configured', () =>
  withServer({ organizerPubkey: ORGANIZER_CONFIG.organizerPubkey }, async (s) => {
    const res = await putPlace(s.base, ID, STAGE);
    assert.equal(res.status, 503);
    assert.deepEqual(await res.json(), { error: 'disabled' });
    assert.equal((await getJson(s.base, '/v1/announcements')).status, 200, 'announcements need only the key');
  }));

test('every place field is validated', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    const bad = [
      ['name', { name: '' }],
      ['name', { name: '   ' }],
      ['name', { name: 'x'.repeat(61) }],
      ['name', { name: 'line\nbreak' }],
      ['name', { name: 7 }],
      ['name', { name: undefined }],
      ['category', { category: 'casino' }],
      ['category', { category: 'Stage' }],
      ['category', { category: undefined }],
      ['lat', { lat: 90.0001 }],
      ['lat', { lat: -91 }],
      ['lat', { lat: '44.4' }],
      ['lat', { lat: null }],
      ['lon', { lon: 180.5 }],
      ['lon', { lon: -181 }],
      ['lon', { lon: undefined }],
      ['radius', { radiusM: 9 }],
      ['radius', { radiusM: 501 }],
      ['radius', { radiusM: 50.5 }],
      ['radius', { radiusM: '50' }],
      ['cells', { cells: [] }],
      ['cells', { cells: '10:20' }],
      ['cells', { cells: Array.from({ length: 401 }, (_, i) => `0:${i}`) }],
      ['cell', { cells: ['10:20', '10;21'] }],
      ['cell', { cells: ['12345678:1'] }],
      ['cell', { cells: [1020] }],
    ];
    for (const [word, change] of bad) {
      const res = await putPlace(s.base, ID, { ...STAGE, ...change });
      assert.equal(res.status, 400, JSON.stringify(change).slice(0, 60));
      assert.deepEqual(await res.json(), { error: word });
    }
    for (const raw of ['{', 'null', '[]', '"x"']) assert.equal((await putPlace(s.base, ID, raw)).status, 400, raw);
    for (const id of ['A1B2C3D4E5F60718', 'a1b2c3d4e5f6071', 'a1b2c3d4e5f607189', 'zzzzzzzzzzzzzzzz']) {
      const res = await putPlace(s.base, id, STAGE);
      assert.equal(res.status, 400, id);
      assert.deepEqual(await res.json(), { error: 'id' });
    }
    assert.equal(s.app.places.size, 0);
    assert.equal((await putPlace(s.base, ID, STAGE)).status, 204);
    // Edges that are allowed: 60 characters (not bytes), the range limits,
    // 400 cells, an unknown extra field.
    const edge = {
      name: 'ș'.repeat(60),
      category: 'medical',
      lat: -90,
      lon: 180,
      radiusM: 500,
      cells: Array.from({ length: 400 }, (_, i) => `-${i}:-0${i}`),
      extra: true,
    };
    assert.equal((await putPlace(s.base, placeId(2), edge)).status, 204);
    const stored = (await getJson(s.base, '/v1/places')).body.places.find((p) => p.id === placeId(2));
    assert.equal(stored.cells.length, 400);
    assert.equal(stored.cells[1], '-1:-1', 'cells are canonical');
    assert.equal(stored.extra, undefined);
    for (const category of ['restaurant', 'bar', 'stage', 'entrance', 'toilets', 'medical', 'other']) {
      assert.equal((await putPlace(s.base, placeId(3), { ...STAGE, category, radiusM: 10, lat: 90, lon: -180 })).status, 204);
    }
  }));

test('a place is replaced by PUT and removed by DELETE', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    assert.equal((await putPlace(s.base, ID, STAGE)).status, 204);
    let { body } = await getJson(s.base, '/v1/places');
    assert.deepEqual(body.places, [{ id: ID, ...STAGE, count: 0 }]);
    const food = { name: 'Food Court', category: 'restaurant', lat: 44.4, lon: 26.1, radiusM: 40, cells: ['5:5', '5:5', '-0:006'] };
    assert.equal((await putPlace(s.base, ID, food)).status, 204);
    ({ body } = await getJson(s.base, '/v1/places'));
    assert.deepEqual(body.places, [{ id: ID, ...food, cells: ['5:5', '0:6'], count: 0 }]);
    assert.equal((await deletePlace(s.base, ID)).status, 204);
    assert.equal((await deletePlace(s.base, ID)).status, 204, 'deleting twice is fine');
    assert.deepEqual((await getJson(s.base, '/v1/places')).body.places, []);
    const wrongMethod = await fetch(`${s.base}/v1/places/${ID}`);
    assert.equal(wrongMethod.status, 405);
    assert.equal((await fetch(`${s.base}/v1/places`, { method: 'POST' })).status, 405);
    assert.equal((await fetch(`${s.base}/v1/places/${ID}/x`)).status, 404);
  }));

test('places are listed by name, then ID', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    await putPlace(s.base, placeId(3), { ...STAGE, name: 'Bar' });
    await putPlace(s.base, placeId(1), { ...STAGE, name: 'Toilets' });
    await putPlace(s.base, placeId(2), { ...STAGE, name: 'Bar' });
    const { body } = await getJson(s.base, '/v1/places');
    assert.deepEqual(body.places.map((p) => p.id), [placeId(2), placeId(3), placeId(1)]);
  }));

test('counts come from crowd reports, with the minimum-count rule', () =>
  withServer({ ...ORGANIZER_CONFIG, minCount: 3 }, async (s) => {
    await putPlace(s.base, ID, STAGE); // cells 10:20 and 10:21
    await putPlace(s.base, placeId(2), { ...STAGE, name: 'Bar', category: 'bar', cells: ['0:0'] });
    await postReports(s.base, [
      { cell: '10:20', token: token(1) },
      { cell: '10:21', token: token(2) },
      { cell: '10:21', token: token(3) },
      { cell: '0:0', token: token(4) },
      { cell: '0:0', token: token(5) },
      { cell: '50:50', token: token(6) },
    ]);
    let { body } = await getJson(s.base, '/v1/places');
    assert.equal(body.now, s.clock.t);
    assert.equal(body.total, 6);
    const count = (b, id) => b.places.find((p) => p.id === id).count;
    assert.equal(count(body, ID), 3, 'three tokens over two cells reach the minimum');
    assert.equal(count(body, placeId(2)), 0, 'two tokens are below the minimum and shown as 0');

    // Token 3 moves out of the stage: 2 left, below the minimum.
    s.advance(10_000);
    await postReports(s.base, [{ cell: '0:0', token: token(3) }]);
    ({ body } = await getJson(s.base, '/v1/places'));
    assert.equal(body.total, 6);
    assert.equal(count(body, ID), 0);
    assert.equal(count(body, placeId(2)), 3);

    // Reports expire after 180 s.
    s.advance(170_001);
    ({ body } = await getJson(s.base, '/v1/places'));
    assert.equal(body.total, 1, 'only the moved token is still fresh');
    assert.equal(count(body, placeId(2)), 0);
  }));

test('a token that moves out of a place stops counting there', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    await putPlace(s.base, ID, STAGE);
    await postReports(s.base, [{ cell: '10:20', token: token(1) }]);
    assert.equal((await getJson(s.base, '/v1/places')).body.places[0].count, 1);
    await postReports(s.base, [{ cell: '10:21', token: token(1) }]);
    assert.equal((await getJson(s.base, '/v1/places')).body.places[0].count, 1, 'still inside, counted once');
    await postReports(s.base, [{ cell: '10:22', token: token(1) }]);
    const { body } = await getJson(s.base, '/v1/places');
    assert.equal(body.places[0].count, 0);
    assert.equal(body.total, 1);
  }));

test('at most 200 places; replacing one at the cap still works', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    for (let i = 1; i <= 200; i++) assert.equal((await putPlace(s.base, placeId(i), STAGE)).status, 204);
    const res = await putPlace(s.base, placeId(201), STAGE);
    assert.equal(res.status, 409);
    assert.deepEqual(await res.json(), { error: 'too_many_places' });
    assert.equal((await putPlace(s.base, placeId(200), { ...STAGE, name: 'Replaced' })).status, 204);
    assert.equal((await deletePlace(s.base, placeId(1))).status, 204);
    assert.equal((await putPlace(s.base, placeId(201), STAGE)).status, 204);
    assert.equal(s.app.places.size, 200);
  }));

test('stats report anonymous totals and a per-minute history', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    const org = { 'X-FF-Organizer': TEST_TOKEN };
    const { privateKey } = deriveCredentials('test-organizer-code-0001');
    await putPlace(s.base, ID, STAGE);
    await postPacket(s.base, tag(1), Buffer.from('a'));
    await postPacket(s.base, tag(1), Buffer.from('b'));
    await postPacket(s.base, tag(2), Buffer.from('c'));
    await postReports(s.base, [
      { cell: '1:1', token: token(1) },
      { cell: '1:1', token: token(2) },
      { cell: '2:2', token: token(3) },
    ]);
    const parts = signAnnouncement({ privateKey, issuedAt: s.clock.t / 1000, validMinutes: 30, kind: 2, text: 'Storm at 21:00' });
    assert.equal((await postAnnouncement(s.base, parts)).status, 204);

    let { status, body } = await getJson(s.base, '/v1/stats', org);
    assert.equal(status, 200);
    assert.deepEqual(body, {
      now: s.clock.t,
      activeTokens: 3,
      occupiedCells: 2,
      activeGroups: 2,
      storedPackets: 3,
      places: 1,
      announcements: 1,
      // This minute was sampled when the server started, before any report.
      history: [{ t: Math.floor(s.clock.t / 60_000) * 60_000, activeTokens: 0 }],
    });

    // Just over 10 minutes later the first packets, reports and the announcement are stale.
    s.advance(599_999);
    await postPacket(s.base, tag(3), Buffer.from('d'));
    s.advance(2);
    ({ body } = await getJson(s.base, '/v1/stats', org));
    assert.equal(body.activeTokens, 0);
    assert.equal(body.occupiedCells, 0);
    assert.equal(body.activeGroups, 1);
    assert.equal(body.storedPackets, 1);
    assert.equal(body.places, 1);
    assert.equal(body.announcements, 1, 'valid for 30 minutes');
  }));

test('the history keeps one sample per minute for the last 60 minutes', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    // Start on a minute boundary. 90 minutes; the sweep runs every 5 s in
    // production, here 4 times a minute, and one token reports per minute.
    const start = Math.ceil(s.clock.t / 60_000) * 60_000;
    s.clock.t = start;
    for (let minute = 0; minute < 90; minute++) {
      s.app.crowd.report(token(minute + 1), 0, minute);
      for (let k = 0; k < 4; k++) {
        s.app.sweep();
        s.advance(15_000);
      }
    }
    const { body } = await getJson(s.base, '/v1/stats', { 'X-FF-Organizer': TEST_TOKEN });
    // The request itself ticks minute 90, so minutes 31...90 are kept.
    assert.equal(body.history.length, 60);
    body.history.forEach((sample, i) => assert.equal(sample.t, start + (31 + i) * 60_000));
    // A report counts until it is 180 s old, so four are active when the
    // minute is sampled (this minute and the three before).
    assert.ok(body.history.slice(0, -1).every((sample) => sample.activeTokens === 4));
    assert.equal(body.history.at(-1).activeTokens, 3, 'no report yet in minute 90');
  }));
