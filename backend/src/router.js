// HTTP request handling for API version 1. No request is ever logged.

import { createHash, timingSafeEqual } from 'node:crypto';
import { AnnouncementError, MAX_PARTS, verifyAnnouncement } from './organizer.js';
import { PLACE_ID_RE, validatePlace } from './placeStore.js';
import { rateKey } from './rateLimiter.js';

const TAG_RE = /^[0-9a-f]{16}$/;
const TOKEN_RE = /^[0-9a-f]{32}$/;
const CELL_RE = /^(-?[0-9]{1,7}):(-?[0-9]{1,8})$/;
const INT_RE = /^-?[0-9]{1,9}$/;
const SINCE_RE = /^[0-9]{1,15}$/;
const PACKETS_PATH_RE = /^\/v1\/groups\/([^/]*)\/packets$/;
const PLACE_PATH_RE = /^\/v1\/places\/([^/]*)$/;

const MAX_PACKET_BYTES = 256;
const MAX_REPORTS_BODY_BYTES = 16 * 1024;
const MAX_REPORTS = 50;
const MAX_RADIUS = 40;
const DEFAULT_LOOKBACK_MS = 600_000;
const WINDOW_SECONDS = 180;
const MAX_ANNOUNCEMENT_BODY_BYTES = 4 * 1024;
const MAX_PLACE_BODY_BYTES = 16 * 1024;

class HttpError extends Error {
  constructor(status, word, headers) {
    super(word);
    this.status = status;
    this.word = word;
    this.headers = headers;
  }
}

function send(res, status, body, headers = {}) {
  if (res.headersSent || res.destroyed) return;
  if (status === 204) {
    res.writeHead(204, { 'Cache-Control': 'no-store', ...headers });
    res.end();
    return;
  }
  const text = JSON.stringify(body);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(text),
    'Cache-Control': 'no-store',
    ...headers,
  });
  res.end(text);
}

function digest(value) {
  return createHash('sha256').update(String(value)).digest();
}

// Reads the request body, enforcing the size limit while streaming and a
// timeout for the whole body.
function readBody(req, limit, timeoutMs) {
  return new Promise((resolve, reject) => {
    const declared = req.headers['content-length'];
    if (declared !== undefined && Number(declared) > limit) {
      reject(new HttpError(413, 'too_large'));
      return;
    }
    const chunks = [];
    let size = 0;
    let done = false;
    const finish = (err, value) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      req.off('data', onData);
      req.off('end', onEnd);
      req.off('error', onError);
      req.off('aborted', onAborted);
      if (err) {
        req.on('error', () => {});
        reject(err);
      } else {
        resolve(value);
      }
    };
    const onData = (chunk) => {
      size += chunk.length;
      if (size > limit) finish(new HttpError(413, 'too_large'));
      else chunks.push(chunk);
    };
    const onEnd = () => finish(null, Buffer.concat(chunks, size));
    const onError = () => finish(new HttpError(400, 'aborted'));
    const onAborted = () => finish(new HttpError(400, 'aborted'));
    const timer = setTimeout(() => finish(new HttpError(408, 'timeout')), timeoutMs);
    req.on('data', onData);
    req.on('end', onEnd);
    req.on('error', onError);
    req.on('aborted', onAborted);
  });
}

async function readJson(req, limit, timeoutMs) {
  const body = await readBody(req, limit, timeoutMs);
  try {
    return JSON.parse(body.toString('utf8'));
  } catch {
    throw new HttpError(400, 'json');
  }
}

function isObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

export function createHandler({
  config,
  packets,
  crowd,
  limiter,
  tagLimiter,
  announcements,
  places,
  history,
  organizerKey,
  persist = () => true,
  now,
}) {
  const keyDigest = config.apiKey ? digest(config.apiKey) : null;
  const organizerDigest = config.organizerToken ? digest(config.organizerToken) : null;

  function requireAnnouncements() {
    if (!organizerKey) throw new HttpError(503, 'disabled');
  }

  // Organizer-only routes need both the public key and the token configured,
  // and the request must carry the token. Compared as SHA-256 digests in
  // constant time, so neither the length nor a prefix leaks.
  function requireOrganizer(req) {
    if (!organizerKey || !organizerDigest) throw new HttpError(503, 'disabled');
    const given = req.headers['x-ff-organizer'];
    if (typeof given !== 'string' || !timingSafeEqual(digest(given), organizerDigest)) {
      throw new HttpError(403, 'forbidden');
    }
  }

  function getAnnouncements(res) {
    const list = announcements.list();
    send(res, 200, {
      now: now(),
      announcements: list.map((a) => ({ id: a.id, parts: a.parts.map((b) => b.toString('base64')) })),
    });
  }

  async function postAnnouncement(req, res) {
    const doc = await readJson(req, MAX_ANNOUNCEMENT_BODY_BYTES, config.bodyTimeoutMs);
    if (!isObject(doc) || !Array.isArray(doc.parts)) throw new HttpError(400, 'parts');
    if (doc.parts.length > MAX_PARTS) throw new HttpError(400, 'too_many_parts');
    let verified;
    try {
      verified = verifyAnnouncement(doc.parts, organizerKey, now());
    } catch (err) {
      if (err instanceof AnnouncementError) throw new HttpError(err.status, err.word);
      throw err;
    }
    const before = announcements.snapshot();
    if (announcements.add(verified) && !persist()) {
      announcements.restore(before);
      throw new HttpError(500, 'storage');
    }
    send(res, 204);
  }

  function getPlaces(res) {
    crowd.sweep();
    send(res, 200, { now: now(), total: crowd.tokenCount, places: places.withCounts(config.minCount) });
  }

  async function putPlace(req, res, id) {
    const doc = await readJson(req, MAX_PLACE_BODY_BYTES, config.bodyTimeoutMs);
    const place = validatePlace(doc, (word) => {
      throw new HttpError(400, word);
    });
    const before = places.snapshot();
    if (!places.put(id, place)) throw new HttpError(409, 'too_many_places');
    if (!persist()) {
      places.restore(before);
      throw new HttpError(500, 'storage');
    }
    send(res, 204);
  }

  function deletePlace(res, id) {
    const before = places.snapshot();
    if (places.delete(id) && !persist()) {
      places.restore(before);
      throw new HttpError(500, 'storage');
    }
    send(res, 204);
  }

  function getStats(res) {
    history.tick();
    packets.sweep();
    crowd.sweep();
    send(res, 200, {
      now: now(),
      activeTokens: crowd.tokenCount,
      occupiedCells: crowd.cells.size,
      // Packets live 600 s, so every stored tag had a packet in the last 600 s.
      activeGroups: packets.tagCount,
      storedPackets: packets.packetCount,
      places: places.size,
      announcements: announcements.list().length,
      history: history.list(),
    });
  }

  function clientAddress(req) {
    if (config.trustProxy) {
      const cf = req.headers['cf-connecting-ip'];
      if (typeof cf === 'string' && cf.trim()) return cf.trim();
      const xff = req.headers['x-forwarded-for'];
      if (typeof xff === 'string') {
        const first = xff.split(',')[0].trim();
        if (first) return first;
      }
    }
    return req.socket.remoteAddress || 'unknown';
  }

  function checkKey(req) {
    if (!keyDigest) return;
    const given = req.headers['x-ff-key'];
    if (typeof given !== 'string' || !timingSafeEqual(digest(given), keyDigest)) {
      throw new HttpError(401, 'unauthorized');
    }
  }

  function allow(req, ...methods) {
    if (!methods.includes(req.method)) {
      throw new HttpError(405, 'method', { Allow: methods.join(', ') });
    }
  }

  async function postPacket(req, res, tag) {
    const body = await readBody(req, MAX_PACKET_BYTES, config.bodyTimeoutMs);
    if (body.length === 0) throw new HttpError(400, 'empty');
    // One bucket per (client address, tag), spent only by a packet that adds
    // an entry to the group: copies and replacements cannot push others out.
    let verdict = null;
    const outcome = packets.add(tag, body, () => {
      verdict = tagLimiter.take(`${rateKey(clientAddress(req))}|${tag}`);
      return verdict.ok;
    });
    if (outcome === 'refused') {
      throw new HttpError(429, 'rate_limited', { 'Retry-After': String(verdict.retryAfter) });
    }
    send(res, 204);
  }

  function getPackets(res, tag, url) {
    const t = now();
    const raw = url.searchParams.get('since');
    const since = raw !== null && SINCE_RE.test(raw) ? Number(raw) : t - DEFAULT_LOOKBACK_MS;
    const list = packets.list(tag, since);
    send(res, 200, { now: t, packets: list.map((b) => b.toString('base64')) });
  }

  async function postReports(req, res) {
    const body = await readBody(req, MAX_REPORTS_BODY_BYTES, config.bodyTimeoutMs);
    let doc;
    try {
      doc = JSON.parse(body.toString('utf8'));
    } catch {
      throw new HttpError(400, 'json');
    }
    if (doc === null || typeof doc !== 'object' || Array.isArray(doc) || doc.v !== 1) {
      throw new HttpError(400, 'version');
    }
    const reports = doc.reports;
    if (!Array.isArray(reports) || reports.length < 1 || reports.length > MAX_REPORTS) {
      throw new HttpError(400, 'reports');
    }
    const parsed = reports.map((r) => {
      if (r === null || typeof r !== 'object' || Array.isArray(r)) throw new HttpError(400, 'report');
      if (typeof r.token !== 'string' || !TOKEN_RE.test(r.token)) throw new HttpError(400, 'token');
      const m = typeof r.cell === 'string' ? CELL_RE.exec(r.cell) : null;
      if (!m) throw new HttpError(400, 'cell');
      // Canonical integers ("-0" -> 0, "007" -> 7) so that the radius
      // arithmetic and the reported cell names agree.
      return { token: r.token, row: Number(m[1]) + 0, col: Number(m[2]) + 0 };
    });
    for (const r of parsed) crowd.report(r.token, r.row, r.col);
    send(res, 204);
  }

  function getCells(res, url) {
    const q = url.searchParams;
    const row = q.get('row');
    const col = q.get('col');
    const radius = q.get('radius');
    if (row === null || col === null || !INT_RE.test(row) || !INT_RE.test(col)) {
      throw new HttpError(400, 'position');
    }
    if (radius === null || !/^[0-9]{1,2}$/.test(radius)) throw new HttpError(400, 'radius');
    const r = Number(radius);
    if (r < 1 || r > MAX_RADIUS) throw new HttpError(400, 'radius');
    const result = crowd.query(Number(row) + 0, Number(col) + 0, r, config.minCount);
    send(res, 200, { now: now(), windowSeconds: WINDOW_SECONDS, total: result.total, cells: result.cells });
  }

  async function route(req, res) {
    let url;
    try {
      url = new URL(req.url, 'http://localhost');
    } catch {
      throw new HttpError(400, 'url');
    }
    const path = url.pathname;

    if (path === '/healthz') {
      allow(req, 'GET', 'HEAD');
      send(res, 200, { ok: true });
      return;
    }

    const verdict = limiter.take(clientAddress(req));
    if (!verdict.ok) {
      throw new HttpError(429, 'rate_limited', { 'Retry-After': String(verdict.retryAfter) });
    }
    checkKey(req);

    const pm = PACKETS_PATH_RE.exec(path);
    if (pm) {
      allow(req, 'GET', 'POST');
      const tag = pm[1];
      if (!TAG_RE.test(tag)) throw new HttpError(400, 'tag');
      if (req.method === 'POST') await postPacket(req, res, tag);
      else getPackets(res, tag, url);
      return;
    }
    if (path === '/v1/crowd/reports') {
      allow(req, 'POST');
      await postReports(req, res);
      return;
    }
    if (path === '/v1/crowd/cells') {
      allow(req, 'GET');
      getCells(res, url);
      return;
    }
    if (path === '/v1/announcements') {
      allow(req, 'GET', 'POST');
      requireAnnouncements();
      if (req.method === 'POST') await postAnnouncement(req, res);
      else getAnnouncements(res);
      return;
    }
    if (path === '/v1/places') {
      allow(req, 'GET');
      getPlaces(res);
      return;
    }
    const placeMatch = PLACE_PATH_RE.exec(path);
    if (placeMatch) {
      allow(req, 'PUT', 'DELETE');
      requireOrganizer(req);
      const id = placeMatch[1];
      if (!PLACE_ID_RE.test(id)) throw new HttpError(400, 'id');
      if (req.method === 'PUT') await putPlace(req, res, id);
      else deletePlace(res, id);
      return;
    }
    if (path === '/v1/stats') {
      allow(req, 'GET');
      requireOrganizer(req);
      getStats(res);
      return;
    }
    throw new HttpError(404, 'not_found');
  }

  return function handler(req, res) {
    route(req, res).catch((err) => {
      if (err instanceof HttpError) {
        // If the body was not read to the end, close the connection rather
        // than reading the rest of it.
        const unread = !req.complete;
        const headers = { ...(err.headers || {}) };
        if (unread) headers.Connection = 'close';
        send(res, err.status, { error: err.word }, headers);
        if (unread) res.once('finish', () => req.socket?.destroySoon?.());
        return;
      }
      console.error(`request failed: ${err?.constructor?.name ?? 'Error'}`);
      send(res, 500, { error: 'internal' }, { Connection: 'close' });
    });
  };
}
