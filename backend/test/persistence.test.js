import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { T0, TEST_CODE, ORGANIZER_CONFIG, withServer, getJson, putPlace, deletePlace, postAnnouncement } from './helpers.js';
import { deriveCredentials, signAnnouncement } from '../src/organizer.js';

const { privateKey } = deriveCredentials(TEST_CODE);
const STAGE = { name: 'Main Stage', category: 'stage', lat: 44.4268, lon: 26.1025, radiusM: 80, cells: ['10:20'] };
const BAR = { name: 'Bar', category: 'bar', lat: 44.427, lon: 26.103, radiusM: 30, cells: ['11:20', '11:21'] };

function tempFile() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ff-backend-'));
  return { dir, file: path.join(dir, 'data.json'), cleanup: () => fs.rmSync(dir, { recursive: true, force: true }) };
}

function announcement(id, validMinutes, issuedAt = T0 / 1000) {
  return signAnnouncement({ privateKey, id: Buffer.from(id, 'hex'), issuedAt, validMinutes, kind: 0, text: `Notice ${id}` });
}

test('places and announcements survive a restart with the same file', async () => {
  const tmp = tempFile();
  const logs = [];
  const config = { ...ORGANIZER_CONFIG, dataFile: tmp.file };
  try {
    await withServer(
      config,
      async (s) => {
        assert.equal((await putPlace(s.base, 'aaaaaaaaaaaaaaaa', STAGE)).status, 204);
        assert.equal((await putPlace(s.base, 'bbbbbbbbbbbbbbbb', BAR)).status, 204);
        assert.equal((await putPlace(s.base, 'cccccccccccccccc', BAR)).status, 204);
        assert.equal((await deletePlace(s.base, 'cccccccccccccccc')).status, 204);
        assert.equal((await postAnnouncement(s.base, announcement('0000000000000001', 60))).status, 204);
        assert.equal((await postAnnouncement(s.base, announcement('0000000000000002', 5))).status, 204);
        // Written atomically: only the data file is left in the directory.
        assert.deepEqual(fs.readdirSync(tmp.dir), ['data.json']);
        const saved = JSON.parse(fs.readFileSync(tmp.file, 'utf8'));
        assert.equal(saved.v, 1);
        assert.equal(saved.places.length, 2);
        assert.equal(saved.announcements.length, 2);
      },
      { log: (line) => logs.push(line) },
    );
    assert.deepEqual(logs, ['data file not found, starting empty']);

    // Restart 10 minutes later: the 5-minute announcement has expired.
    logs.length = 0;
    await withServer(
      config,
      async (s) => {
        const places = (await getJson(s.base, '/v1/places')).body.places;
        assert.deepEqual(places, [
          { id: 'bbbbbbbbbbbbbbbb', ...BAR, count: 0 },
          { id: 'aaaaaaaaaaaaaaaa', ...STAGE, count: 0 },
        ]);
        const list = (await getJson(s.base, '/v1/announcements')).body.announcements;
        assert.deepEqual(list, [
          { id: '0000000000000001', parts: announcement('0000000000000001', 60).map((p) => p.toString('base64')) },
        ]);
        // The next change rewrites the file without the expired announcement.
        assert.equal((await deletePlace(s.base, 'aaaaaaaaaaaaaaaa')).status, 204);
        const saved = JSON.parse(fs.readFileSync(tmp.file, 'utf8'));
        assert.deepEqual(saved.places.map((p) => p.id), ['bbbbbbbbbbbbbbbb']);
        assert.deepEqual(saved.announcements.map((a) => a.id), ['0000000000000001']);
      },
      { t: T0 + 600_000, log: (line) => logs.push(line) },
    );
    assert.deepEqual(logs, []);

    // A server with another organizer key does not load announcements it
    // cannot verify, but keeps the places.
    const other = deriveCredentials('another-organizer');
    await withServer({ organizerPubkey: other.publicKeyHex, organizerToken: other.tokenHex, dataFile: tmp.file }, async (s) => {
      assert.equal((await getJson(s.base, '/v1/announcements')).body.announcements.length, 0);
      assert.equal((await getJson(s.base, '/v1/places')).body.places.length, 1);
    });
  } finally {
    tmp.cleanup();
  }
});

test('a corrupt data file starts empty with one log line (the file itself is kept: see review-fixes.test.js)', async () => {
  const tmp = tempFile();
  try {
    for (const content of ['{not json', '[]', '{"v":2,"places":[],"announcements":[]}', '{"v":1,"places":{}}', '']) {
      fs.writeFileSync(tmp.file, content);
      const logs = [];
      await withServer(
        { ...ORGANIZER_CONFIG, dataFile: tmp.file },
        async (s) => {
          assert.deepEqual((await getJson(s.base, '/v1/places')).body.places, []);
          assert.equal((await putPlace(s.base, 'aaaaaaaaaaaaaaaa', STAGE)).status, 204, 'a change replaces the corrupt file');
        },
        { log: (line) => logs.push(line) },
      );
      assert.equal(logs.length, 1, JSON.stringify(content));
      assert.match(logs[0], /^data file corrupt, kept as data\.json\.corrupt-\d+, starting empty$/);
      assert.equal(JSON.parse(fs.readFileSync(tmp.file, 'utf8')).places.length, 1);
      for (const f of fs.readdirSync(tmp.dir)) if (f !== 'data.json') fs.unlinkSync(path.join(tmp.dir, f));
    }
    // Bad entries inside a well-formed file are skipped one by one.
    const [part] = announcement('0000000000000003', 60);
    const tampered = Buffer.from(part);
    tampered[20] ^= 1;
    fs.writeFileSync(
      tmp.file,
      JSON.stringify({
        v: 1,
        places: [{ id: 'aaaaaaaaaaaaaaaa', ...STAGE }, { id: 'BAD', ...STAGE }, { id: 'bbbbbbbbbbbbbbbb', ...STAGE, radiusM: 1 }, null],
        announcements: [{ id: 'x', parts: [tampered.toString('base64')] }, null, { parts: announcement('0000000000000004', 60).map((p) => p.toString('base64')) }],
      }),
    );
    const logs = [];
    await withServer(
      { ...ORGANIZER_CONFIG, dataFile: tmp.file },
      async (s) => {
        assert.deepEqual((await getJson(s.base, '/v1/places')).body.places.map((p) => p.id), ['aaaaaaaaaaaaaaaa']);
        assert.deepEqual((await getJson(s.base, '/v1/announcements')).body.announcements.map((a) => a.id), ['0000000000000004']);
      },
      { log: (line) => logs.push(line) },
    );
    assert.deepEqual(logs, []);
  } finally {
    tmp.cleanup();
  }
});

test('without a data file nothing is written', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    assert.equal((await putPlace(s.base, 'aaaaaaaaaaaaaaaa', STAGE)).status, 204);
    assert.equal(s.app.config.dataFile, '');
  }));

test('organizer configuration from the environment', async () => {
  const { loadConfig } = await import('../src/config.js');
  const d = loadConfig({});
  assert.deepEqual([d.organizerPubkey, d.organizerToken, d.dataFile], ['', '', '']);
  const hex = 'AB'.repeat(32);
  const c = loadConfig({ FF_ORGANIZER_PUBKEY: ` ${hex} `, FF_ORGANIZER_TOKEN: 'cd'.repeat(32), FF_DATA_FILE: '/tmp/x.json' });
  assert.deepEqual([c.organizerPubkey, c.organizerToken, c.dataFile], ['ab'.repeat(32), 'cd'.repeat(32), '/tmp/x.json']);
  const bad = loadConfig({ FF_ORGANIZER_PUBKEY: 'abc', FF_ORGANIZER_TOKEN: 'z'.repeat(64), FF_DATA_FILE: '  ' });
  assert.deepEqual([bad.organizerPubkey, bad.organizerToken, bad.dataFile], ['', '', '']);
});
