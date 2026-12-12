import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { sign } from 'node:crypto';
import {
  T0,
  TEST_CODE,
  TEST_PUBKEY,
  TEST_TOKEN,
  ORGANIZER_CONFIG,
  withServer,
  postAnnouncement,
  getJson,
} from './helpers.js';
import {
  deriveCredentials,
  signAnnouncement,
  sliceText,
  verifyAnnouncement,
  publicKeyFromHex,
  SIGN_CONTEXT,
} from '../src/organizer.js';

const org = deriveCredentials(TEST_CODE);
const NOW_S = T0 / 1000;

function announce({ id = 1, issuedAt = NOW_S, validMinutes = 60, kind = 0, text = 'Hello', key = org.privateKey } = {}) {
  const idBytes = Buffer.alloc(8);
  idBytes.writeUInt32BE(id, 4);
  return signAnnouncement({ privateKey: key, id: idBytes, issuedAt, validMinutes, kind, text });
}

// Signs a part with arbitrary header values and raw slice bytes, so tests can
// build sets the sender would never produce.
function rawPart({ id = 9, issuedAt = NOW_S, validMinutes = 60, kind = 0, index = 0, count = 1, slice = Buffer.alloc(0), key = org.privateKey }) {
  const header = Buffer.alloc(18);
  header.writeUInt8(1, 0);
  header.writeUInt32BE(id, 5);
  header.writeUInt32BE(issuedAt, 9);
  header.writeUInt16BE(validMinutes, 13);
  header.writeUInt8(kind, 15);
  header.writeUInt8((index << 4) | count, 16);
  header.writeUInt8(slice.length, 17);
  const body = Buffer.concat([header, slice]);
  return Buffer.concat([body, sign(null, Buffer.concat([SIGN_CONTEXT, body]), key)]);
}

function flip(buf, byte, bit = 0) {
  const copy = Buffer.from(buf);
  copy[byte] ^= 1 << bit;
  return copy;
}

async function expectError(s, parts, status, word) {
  const res = await postAnnouncement(s.base, parts);
  const body = await res.json();
  assert.equal(res.status, status, `${word}: ${JSON.stringify(body)}`);
  if (word) assert.equal(body.error, word);
}

test('credentials match the independently computed test vectors', () => {
  assert.equal(org.publicKeyHex, TEST_PUBKEY);
  assert.equal(org.tokenHex, TEST_TOKEN);
  assert.equal(org.seed.toString('hex'), '14862c0395a2900ce04237f77d5672a2eb605e1c01eebc83241c918cc3b635da');
  const [part] = signAnnouncement({
    privateKey: org.privateKey,
    id: Buffer.from('0102030405060708', 'hex'),
    issuedAt: 1765540800,
    validMinutes: 90,
    kind: 1,
    text: 'Headliner moved to 23:30',
  });
  assert.equal(
    part.toString('hex'),
    '010102030405060708693c03c0005a010118486561646c696e6572206d6f76656420746f2032333a3330' +
      '918a4c3caae3045ec2bd96c32ca1d83f07169b3b47b9c75bfde1057a969be5b566db6623b7dee6a0' +
      '03fecf646d652751923314b9753e2b2b7937622d7236b20a',
  );
  const other = deriveCredentials('test-organizer-code-0002');
  assert.notEqual(other.publicKeyHex, org.publicKeyHex);
  assert.notEqual(other.tokenHex, org.tokenHex);
});

test('text is cut between characters into at most four slices', () => {
  assert.deepEqual(sliceText('').map((b) => b.length), [0]);
  assert.deepEqual(sliceText('a'.repeat(76)).map((b) => b.length), [76]);
  assert.deepEqual(sliceText('a'.repeat(77)).map((b) => b.length), [76, 1]);
  assert.deepEqual(sliceText('a'.repeat(304)).map((b) => b.length), [76, 76, 76, 76]);
  // 'é' is 2 bytes: 38 fit exactly, then one more starts a new slice.
  assert.deepEqual(sliceText('é'.repeat(39)).map((b) => b.length), [76, 2]);
  // A 4-byte character never straddles a slice.
  const mixed = sliceText(`${'a'.repeat(74)}😀b`);
  assert.deepEqual(mixed.map((b) => b.length), [74, 5]);
  for (const s of mixed) assert.equal(Buffer.from(s.toString('utf8'), 'utf8').length, s.length);
  assert.throws(() => sliceText('a'.repeat(305)), RangeError);
  // 152 three-byte characters are 456 bytes: too long.
  assert.throws(() => sliceText('€'.repeat(152)), RangeError);
});

test('a valid 1-part and 4-part announcement are accepted and read back', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    const one = announce({ id: 1, text: 'Gates open at 18:00', kind: 0 });
    assert.equal(one.length, 1);
    assert.equal((await postAnnouncement(s.base, one)).status, 204);
    const four = announce({ id: 2, text: 'ș'.repeat(152), kind: 2, issuedAt: NOW_S + 1 });
    assert.equal(four.length, 4);
    // Parts may arrive in any order.
    assert.equal((await postAnnouncement(s.base, [four[2], four[0], four[3], four[1]])).status, 204);
    const { status, body } = await getJson(s.base, '/v1/announcements');
    assert.equal(status, 200);
    assert.equal(body.now, s.clock.t);
    assert.deepEqual(body.announcements, [
      { id: '0000000000000002', parts: four.map((p) => p.toString('base64')) },
      { id: '0000000000000001', parts: one.map((p) => p.toString('base64')) },
    ]);
    // Posting the same ID again is a no-op.
    assert.equal((await postAnnouncement(s.base, one)).status, 204);
    assert.equal((await getJson(s.base, '/v1/announcements')).body.announcements.length, 2);
  }));

test('flipped bits, wrong keys and bad encodings are rejected', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    const [part] = announce({ text: 'Weather warning' });
    await expectError(s, [flip(part, 18)], 403, 'signature'); // text
    await expectError(s, [flip(part, 10)], 403, 'signature'); // issuedAt
    await expectError(s, [flip(part, 3)], 403, 'signature'); // ID
    await expectError(s, [flip(part, 15)], 403, 'signature'); // kind 0 -> 1
    await expectError(s, [flip(part, part.length - 1)], 403, 'signature'); // signature
    await expectError(s, [flip(part, part.length - 64, 7)], 403, 'signature');
    await expectError(s, [flip(part, 0, 1)], 400, 'part_version'); // version 1 -> 3
    await expectError(s, [flip(part, 17)], 400, 'part_size'); // textLength no longer matches
    const stranger = deriveCredentials('not-the-organizer');
    await expectError(s, announce({ key: stranger.privateKey }), 403, 'signature');
    await expectError(s, [part.subarray(0, part.length - 1)], 400, 'part_size');
    await expectError(s, ['not base64!'], 400, 'part_encoding');
    await expectError(s, [part.toString('base64url')], 400);
    await expectError(s, [42], 400, 'part_encoding');
    await expectError(s, [], 400, 'parts');
    await expectError(s, '{"parts":"x"}', 400, 'parts');
    await expectError(s, '[]', 400, 'parts');
    await expectError(s, '{', 400, 'json');
    // A signed part with impossible header values.
    await expectError(s, [rawPart({ validMinutes: 0 })], 400, 'part_validity');
    await expectError(s, [rawPart({ validMinutes: 1441 })], 400, 'part_validity');
    await expectError(s, [rawPart({ kind: 4 })], 400, 'part_kind');
    await expectError(s, [rawPart({ index: 1, count: 1 })], 400, 'part_index');
    await expectError(s, [rawPart({ count: 0 })], 400, 'part_index');
    await expectError(s, [rawPart({ count: 5 })], 400, 'part_index');
    assert.equal(s.app.announcements.size, 0);
  }));

test('incomplete, mixed and inconsistent sets are rejected', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    const a = announce({ id: 1, text: 'x'.repeat(300) });
    const b = announce({ id: 2, text: 'y'.repeat(300) });
    await expectError(s, a.slice(0, 3), 400, 'incomplete');
    await expectError(s, [a[0]], 400, 'incomplete');
    await expectError(s, [a[0], a[1], a[2], a[2]], 400, 'duplicate_part');
    await expectError(s, [a[0], a[1], a[2], b[3]], 400, 'mixed_ids');
    await expectError(s, [...a, a[0]], 400, 'too_many_parts');
    // Same ID, a header field that differs between parts.
    const base = { id: 7, count: 2, slice: Buffer.from('ab') };
    await expectError(s, [rawPart({ ...base, index: 0 }), rawPart({ ...base, index: 1, kind: 3 })], 400, 'inconsistent');
    await expectError(s, [rawPart({ ...base, index: 0 }), rawPart({ ...base, index: 1, validMinutes: 61 })], 400, 'inconsistent');
    await expectError(s, [rawPart({ ...base, index: 0 }), rawPart({ ...base, index: 1, issuedAt: NOW_S + 1 })], 400, 'inconsistent');
    await expectError(s, [rawPart({ ...base, index: 0 }), rawPart({ ...base, index: 1, count: 3 })], 400, 'inconsistent');
    assert.equal(s.app.announcements.size, 0);
    // The consistent version of that set is fine.
    assert.equal((await postAnnouncement(s.base, [rawPart({ ...base, index: 0 }), rawPart({ ...base, index: 1 })])).status, 204);
  }));

test('the joined text must be valid UTF-8 of at most 304 bytes', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    await expectError(s, [rawPart({ slice: Buffer.from([0x61, 0xff]) })], 400, 'text');
    await expectError(s, [rawPart({ slice: Buffer.from([0xc3]) })], 400, 'text'); // truncated character
    await expectError(s, [rawPart({ slice: Buffer.from([0xed, 0xa0, 0x80]) })], 400, 'text'); // surrogate
    // Slices that are each invalid but join into valid text: only the joined
    // text is checked.
    const e = Buffer.from('é');
    const split = [rawPart({ id: 3, count: 2, index: 0, slice: e.subarray(0, 1) }), rawPart({ id: 3, count: 2, index: 1, slice: e.subarray(1) })];
    assert.equal((await postAnnouncement(s.base, split)).status, 204);
    // Oversize: a slice of 77 bytes, a body over the limit.
    await expectError(s, [rawPart({ slice: Buffer.alloc(77, 0x61) })], 400, 'part_size');
    const huge = JSON.stringify({ parts: ['A'.repeat(5000)] });
    assert.equal((await postAnnouncement(s.base, huge)).status, 413);
    await expectError(s, ['A'.repeat(300)], 400, 'part_encoding');
  }));

test('time window: expired and far-future announcements are rejected', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    // Issued 60 min ago, valid 60 min: the window has just closed.
    await expectError(s, announce({ id: 1, issuedAt: NOW_S - 3600, validMinutes: 60 }), 400, 'expired');
    assert.equal((await postAnnouncement(s.base, announce({ id: 2, issuedAt: NOW_S - 3599, validMinutes: 60 }))).status, 204);
    await expectError(s, announce({ id: 3, issuedAt: NOW_S + 121 }), 400, 'future');
    assert.equal((await postAnnouncement(s.base, announce({ id: 4, issuedAt: NOW_S + 120 }))).status, 204);
  }));

test('listing is newest first and drops announcements when they expire', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    await postAnnouncement(s.base, announce({ id: 1, issuedAt: NOW_S - 600, validMinutes: 20 })); // until +600 s
    await postAnnouncement(s.base, announce({ id: 2, issuedAt: NOW_S, validMinutes: 5 })); // until +300 s
    await postAnnouncement(s.base, announce({ id: 3, issuedAt: NOW_S - 60, validMinutes: 30 })); // until +1740 s
    const ids = async () => (await getJson(s.base, '/v1/announcements')).body.announcements.map((a) => Number.parseInt(a.id, 16));
    assert.deepEqual(await ids(), [2, 3, 1]);
    s.advance(299_999);
    assert.deepEqual(await ids(), [2, 3, 1]);
    s.advance(1);
    assert.deepEqual(await ids(), [3, 1]);
    s.advance(300_000);
    assert.deepEqual(await ids(), [3]);
    s.advance(1_140_000);
    assert.deepEqual(await ids(), []);
    assert.equal(s.app.announcements.size, 0);
  }));

test('at most 50 announcements are kept; the oldest issued goes first', () =>
  withServer(ORGANIZER_CONFIG, async (s) => {
    for (let i = 1; i <= 50; i++) {
      assert.equal((await postAnnouncement(s.base, announce({ id: i, issuedAt: NOW_S - 100 + i }))).status, 204);
    }
    assert.equal(s.app.announcements.size, 50);
    assert.equal((await postAnnouncement(s.base, announce({ id: 51, issuedAt: NOW_S }))).status, 204);
    const list = (await getJson(s.base, '/v1/announcements')).body.announcements;
    assert.equal(list.length, 50);
    assert.equal(list[0].id, (51).toString(16).padStart(16, '0'));
    assert.equal(list.at(-1).id, (2).toString(16).padStart(16, '0'));
    assert.ok(!list.some((a) => a.id === '0000000000000001'));
  }));

test('announcement and organizer routes are disabled without a public key', () =>
  withServer({}, async (s) => {
    const checks = [
      ['GET', '/v1/announcements'],
      ['POST', '/v1/announcements'],
      ['PUT', '/v1/places/0000000000000001'],
      ['DELETE', '/v1/places/0000000000000001'],
      ['GET', '/v1/stats'],
    ];
    for (const [method, path] of checks) {
      const res = await fetch(`${s.base}${path}`, { method, headers: { 'X-FF-Organizer': TEST_TOKEN } });
      assert.equal(res.status, 503, `${method} ${path}`);
      assert.deepEqual(await res.json(), { error: 'disabled' });
    }
    // Reading places needs no organizer configuration.
    assert.equal((await getJson(s.base, '/v1/places')).status, 200);
  }));

test('a public key that is not a valid key also disables', () => {
  assert.equal(publicKeyFromHex('zz'.repeat(32)), null);
  assert.equal(publicKeyFromHex(TEST_PUBKEY.toUpperCase()), null);
  assert.notEqual(publicKeyFromHex(TEST_PUBKEY), null);
});

test('the API key still applies to announcement routes', () =>
  withServer({ ...ORGANIZER_CONFIG, apiKey: 'k' }, async (s) => {
    assert.equal((await postAnnouncement(s.base, announce())).status, 401);
    assert.equal((await postAnnouncement(s.base, announce(), { 'X-FF-Key': 'k' })).status, 204);
  }));

test('the command-line tool derives keys and signs announcements the server accepts', () => {
  const tool = fileURLToPath(new URL('../tools/organizer-keys.js', import.meta.url));
  const keys = execFileSync(process.execPath, [tool, TEST_CODE], { encoding: 'utf8' });
  assert.match(keys, new RegExp(`public key: +${TEST_PUBKEY}`));
  assert.match(keys, new RegExp(`token: +${TEST_TOKEN}`));

  const fresh = execFileSync(process.execPath, [tool, '--new'], { encoding: 'utf8' });
  const code = /code: +(\S+)/.exec(fresh)[1];
  assert.match(code, /^[2-9A-HJ-NP-Z]{4}(-[2-9A-HJ-NP-Z]{4}){7}$/);
  const derived = deriveCredentials(code);
  assert.match(fresh, new RegExp(`public key: +${derived.publicKeyHex}`));
  assert.match(fresh, new RegExp(`token: +${derived.tokenHex}`));

  const text = 'Headliner now at 23:30 — ploaie după miezul nopții';
  const out = execFileSync(process.execPath, [tool, '--sign', TEST_CODE, '1', '90', text], { encoding: 'utf8' });
  const parts = JSON.parse(out);
  const issuedAt = Buffer.from(parts[0], 'base64').readUInt32BE(9);
  const result = verifyAnnouncement(parts, publicKeyFromHex(TEST_PUBKEY), issuedAt * 1000);
  assert.equal(result.text, text);
  assert.equal(result.kind, 1);
  assert.equal(result.validMinutes, 90);

  assert.throws(() => execFileSync(process.execPath, [tool, '--sign', TEST_CODE, '1', '90', 'a'.repeat(305)], { stdio: 'pipe' }));
  assert.throws(() => execFileSync(process.execPath, [tool, '--sign', TEST_CODE, '4', '90', 'x'], { stdio: 'pipe' }));
  assert.throws(() => execFileSync(process.execPath, [tool], { stdio: 'pipe' }));
});
