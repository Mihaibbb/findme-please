// Organizer credentials and signed announcements (format v1).
//
// The organizer code is a secret text. HKDF-SHA256 over its UTF-8 bytes
// (empty salt) gives the Ed25519 signing seed and the backend token. Every
// announcement part is signed on its own, so a phone can check and relay a
// part without having the others.

import { createPrivateKey, createPublicKey, hkdfSync, randomBytes, sign, verify } from 'node:crypto';
import { isUtf8 } from 'node:buffer';

export const SIGN_INFO = 'friendfinder/v1/organizer/sign';
export const TOKEN_INFO = 'friendfinder/v1/organizer/backend';
export const SIGN_CONTEXT = Buffer.from('friendfinder/v1/announcement', 'ascii');

export const VERSION = 1;
export const HEADER_BYTES = 18;
export const SIGNATURE_BYTES = 64;
export const MAX_SLICE_BYTES = 76;
export const MAX_PARTS = 4;
export const MAX_TEXT_BYTES = MAX_SLICE_BYTES * MAX_PARTS; // 304
export const MIN_PART_BYTES = HEADER_BYTES + SIGNATURE_BYTES; // 82
export const MAX_PART_BYTES = MIN_PART_BYTES + MAX_SLICE_BYTES; // 158
export const MAX_VALID_MINUTES = 1440;
export const FUTURE_SKEW_MS = 120_000;
export const KINDS = Object.freeze(['information', 'schedule', 'weather', 'urgent']);

const SPKI_PREFIX = Buffer.from('302a300506032b6570032100', 'hex');
const PKCS8_PREFIX = Buffer.from('302e020100300506032b657004220420', 'hex');
const HEX64_RE = /^[0-9a-f]{64}$/;
const BASE64_RE = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;

// Rejection with the HTTP status and the error word the API answers with.
export class AnnouncementError extends Error {
  constructor(status, word) {
    super(word);
    this.status = status;
    this.word = word;
  }
}

function hkdf(code, info) {
  return Buffer.from(hkdfSync('sha256', Buffer.from(code, 'utf8'), Buffer.alloc(0), Buffer.from(info, 'ascii'), 32));
}

// { seed, publicKey, token } as Buffers, plus the two public values as hex.
export function deriveCredentials(code) {
  if (typeof code !== 'string' || code.length === 0) throw new TypeError('organizer code must be a non-empty string');
  const seed = hkdf(code, SIGN_INFO);
  const token = hkdf(code, TOKEN_INFO);
  const privateKey = createPrivateKey({ key: Buffer.concat([PKCS8_PREFIX, seed]), format: 'der', type: 'pkcs8' });
  const spki = createPublicKey(privateKey).export({ format: 'der', type: 'spki' });
  const publicKey = Buffer.from(spki.subarray(spki.length - 32));
  return {
    seed,
    privateKey,
    publicKey,
    token,
    publicKeyHex: publicKey.toString('hex'),
    tokenHex: token.toString('hex'),
  };
}

// A KeyObject for a 64-hex raw Ed25519 public key, or null if it is not one.
export function publicKeyFromHex(hex) {
  if (typeof hex !== 'string' || !HEX64_RE.test(hex)) return null;
  try {
    return createPublicKey({ key: Buffer.concat([SPKI_PREFIX, Buffer.from(hex, 'hex')]), format: 'der', type: 'spki' });
  } catch {
    return null;
  }
}

// Splits UTF-8 text into slices of at most MAX_SLICE_BYTES, never inside a
// character. Throws if the text is longer than MAX_TEXT_BYTES.
export function sliceText(text) {
  const bytes = Buffer.from(text, 'utf8');
  if (bytes.length > MAX_TEXT_BYTES) throw new RangeError(`text is ${bytes.length} bytes, at most ${MAX_TEXT_BYTES}`);
  const slices = [];
  let current = [];
  let size = 0;
  for (const ch of text) {
    const b = Buffer.from(ch, 'utf8');
    if (size + b.length > MAX_SLICE_BYTES) {
      slices.push(Buffer.concat(current));
      current = [];
      size = 0;
    }
    current.push(b);
    size += b.length;
  }
  slices.push(Buffer.concat(current));
  if (slices.length > MAX_PARTS) throw new RangeError(`text needs ${slices.length} parts, at most ${MAX_PARTS}`);
  return slices;
}

// Builds and signs every part of one announcement. `id` is 8 bytes (random
// when omitted), `issuedAt` whole seconds since the epoch.
export function signAnnouncement({ privateKey, id, issuedAt, validMinutes, kind, text }) {
  const announcementId = id ? Buffer.from(id) : randomBytes(8);
  if (announcementId.length !== 8) throw new RangeError('id must be 8 bytes');
  if (!Number.isInteger(issuedAt) || issuedAt < 0 || issuedAt > 0xffffffff) throw new RangeError('bad issuedAt');
  if (!Number.isInteger(validMinutes) || validMinutes < 1 || validMinutes > MAX_VALID_MINUTES) {
    throw new RangeError('validMinutes must be 1...1440');
  }
  if (!Number.isInteger(kind) || kind < 0 || kind >= KINDS.length) throw new RangeError('kind must be 0...3');
  const slices = sliceText(text);
  return slices.map((slice, index) => {
    const header = Buffer.alloc(HEADER_BYTES);
    header.writeUInt8(VERSION, 0);
    announcementId.copy(header, 1);
    header.writeUInt32BE(issuedAt, 9);
    header.writeUInt16BE(validMinutes, 13);
    header.writeUInt8(kind, 15);
    header.writeUInt8((index << 4) | slices.length, 16);
    header.writeUInt8(slice.length, 17);
    const body = Buffer.concat([header, slice]);
    const signature = sign(null, Buffer.concat([SIGN_CONTEXT, body]), privateKey);
    return Buffer.concat([body, signature]);
  });
}

// Parses one part's layout without checking the signature.
export function parsePart(bytes) {
  if (bytes.length < MIN_PART_BYTES || bytes.length > MAX_PART_BYTES) throw new AnnouncementError(400, 'part_size');
  const version = bytes.readUInt8(0);
  if (version !== VERSION) throw new AnnouncementError(400, 'part_version');
  const textLength = bytes.readUInt8(17);
  if (textLength > MAX_SLICE_BYTES || bytes.length !== HEADER_BYTES + textLength + SIGNATURE_BYTES) {
    throw new AnnouncementError(400, 'part_size');
  }
  const validMinutes = bytes.readUInt16BE(13);
  if (validMinutes < 1 || validMinutes > MAX_VALID_MINUTES) throw new AnnouncementError(400, 'part_validity');
  const kind = bytes.readUInt8(15);
  if (kind >= KINDS.length) throw new AnnouncementError(400, 'part_kind');
  const indexByte = bytes.readUInt8(16);
  const index = indexByte >> 4;
  const count = indexByte & 0x0f;
  if (count < 1 || count > MAX_PARTS || index >= count) throw new AnnouncementError(400, 'part_index');
  const signed = bytes.subarray(0, HEADER_BYTES + textLength);
  return {
    id: bytes.subarray(1, 9).toString('hex'),
    issuedAt: bytes.readUInt32BE(9),
    validMinutes,
    kind,
    index,
    count,
    text: bytes.subarray(HEADER_BYTES, HEADER_BYTES + textLength),
    signed,
    signature: bytes.subarray(HEADER_BYTES + textLength),
    bytes,
  };
}

export function verifyPart(part, publicKey) {
  return verify(null, Buffer.concat([SIGN_CONTEXT, part.signed]), publicKey, part.signature);
}

function decodeBase64(value) {
  if (typeof value !== 'string' || value.length === 0 || value.length > 4 * Math.ceil(MAX_PART_BYTES / 3) || !BASE64_RE.test(value)) {
    throw new AnnouncementError(400, 'part_encoding');
  }
  return Buffer.from(value, 'base64');
}

// Checks a complete set of parts (base64 strings or Buffers) of one
// announcement at time `nowMs`. Returns
// { id, issuedAt, validMinutes, kind, expiresAtMs, text, parts: [Buffer] }
// with parts in index order, or throws AnnouncementError.
export function verifyAnnouncement(encodedParts, publicKey, nowMs) {
  if (!Array.isArray(encodedParts) || encodedParts.length < 1) throw new AnnouncementError(400, 'parts');
  if (encodedParts.length > MAX_PARTS) throw new AnnouncementError(400, 'too_many_parts');
  const parts = encodedParts.map((p) => parsePart(Buffer.isBuffer(p) ? p : decodeBase64(p)));
  for (const part of parts) {
    if (!verifyPart(part, publicKey)) throw new AnnouncementError(403, 'signature');
  }
  const first = parts[0];
  for (const part of parts) {
    if (part.id !== first.id) throw new AnnouncementError(400, 'mixed_ids');
    if (
      part.issuedAt !== first.issuedAt ||
      part.validMinutes !== first.validMinutes ||
      part.kind !== first.kind ||
      part.count !== first.count
    ) {
      throw new AnnouncementError(400, 'inconsistent');
    }
  }
  const ordered = new Array(first.count);
  for (const part of parts) {
    if (ordered[part.index]) throw new AnnouncementError(400, 'duplicate_part');
    ordered[part.index] = part;
  }
  if (parts.length !== first.count) throw new AnnouncementError(400, 'incomplete');
  const text = Buffer.concat(ordered.map((p) => p.text));
  if (text.length > MAX_TEXT_BYTES || !isUtf8(text)) throw new AnnouncementError(400, 'text');
  const issuedAtMs = first.issuedAt * 1000;
  const expiresAtMs = issuedAtMs + first.validMinutes * 60_000;
  if (issuedAtMs > nowMs + FUTURE_SKEW_MS) throw new AnnouncementError(400, 'future');
  if (nowMs >= expiresAtMs) throw new AnnouncementError(400, 'expired');
  return {
    id: first.id,
    issuedAt: first.issuedAt,
    validMinutes: first.validMinutes,
    kind: first.kind,
    expiresAtMs,
    text: text.toString('utf8'),
    parts: ordered.map((p) => Buffer.from(p.bytes)),
  };
}
