import net from 'node:net';
import { createApp } from '../src/app.js';

export const T0 = 1_700_000_000_000;

// Starts a server on a free port with a manual clock.
export async function startServer(config = {}, { t = T0, log } = {}) {
  const clock = { t };
  const app = createApp({
    config: { ratePerSec: 1000, rateBurst: 100_000, tagRatePerSec: 1000, tagRateBurst: 100_000, minCount: 1, ...config },
    now: () => clock.t,
    log,
  });
  const port = await app.listen(0, '127.0.0.1');
  const base = `http://127.0.0.1:${port}`;
  return {
    app,
    clock,
    port,
    base,
    advance(ms) {
      clock.t += ms;
    },
    close: () => {
      app.server.closeAllConnections();
      return app.close();
    },
  };
}

export function tag(n = 1) {
  return n.toString(16).padStart(16, '0');
}

export function token(n = 1) {
  return n.toString(16).padStart(32, '0');
}

export function postPacket(base, t, bytes, headers = {}) {
  return fetch(`${base}/v1/groups/${t}/packets`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/octet-stream', ...headers },
    body: bytes,
  });
}

export async function getPackets(base, t, since, headers = {}) {
  const q = since === undefined ? '' : `?since=${since}`;
  const res = await fetch(`${base}/v1/groups/${t}/packets${q}`, { headers });
  return { status: res.status, body: await res.json() };
}

export function postReports(base, reports, headers = {}) {
  return fetch(`${base}/v1/crowd/reports`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...headers },
    body: typeof reports === 'string' ? reports : JSON.stringify({ v: 1, reports }),
  });
}

export async function getCells(base, row, col, radius, headers = {}) {
  const res = await fetch(`${base}/v1/crowd/cells?row=${row}&col=${col}&radius=${radius}`, { headers });
  return { status: res.status, body: await res.json() };
}

// Sends raw bytes over TCP and resolves with everything received until the
// server closes the connection (or after `waitMs`).
export function rawRequest(port, data, { waitMs = 2000 } = {}) {
  return new Promise((resolve) => {
    const socket = net.connect(port, '127.0.0.1');
    let out = '';
    let closed = false;
    const timer = setTimeout(() => {
      socket.destroy();
      resolve({ data: out, closed });
    }, waitMs);
    socket.on('data', (d) => (out += d.toString('latin1')));
    socket.on('error', () => {});
    socket.on('close', () => {
      closed = true;
      clearTimeout(timer);
      resolve({ data: out, closed });
    });
    socket.on('connect', () => socket.write(data));
  });
}

// The organizer code whose derived values are the README test vectors.
export const TEST_CODE = 'test-organizer-code-0001';
export const TEST_PUBKEY = 'bf54d351f14f3a90bf7f1337de50454ccf7fa297583f3caf199d2ea1a3a96408';
export const TEST_TOKEN = '81c51c83fce580c2e839ef6b15213c4f3efb8082806ab71c1e6cc5108613a9eb';
export const ORGANIZER_CONFIG = Object.freeze({ organizerPubkey: TEST_PUBKEY, organizerToken: TEST_TOKEN });

export async function withServer(config, fn, options) {
  const s = await startServer(config, options);
  try {
    await fn(s);
  } finally {
    await s.close();
  }
}

export function postAnnouncement(base, parts, headers = {}) {
  return fetch(`${base}/v1/announcements`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...headers },
    body: typeof parts === 'string' ? parts : JSON.stringify({ parts: parts.map((p) => (Buffer.isBuffer(p) ? p.toString('base64') : p)) }),
  });
}

export async function getJson(base, path, headers = {}) {
  const res = await fetch(`${base}${path}`, { headers });
  return { status: res.status, body: await res.json() };
}

export function putPlace(base, id, place, headers = { 'X-FF-Organizer': TEST_TOKEN }) {
  return fetch(`${base}/v1/places/${id}`, {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json', ...headers },
    body: typeof place === 'string' ? place : JSON.stringify(place),
  });
}

export function deletePlace(base, id, headers = { 'X-FF-Organizer': TEST_TOKEN }) {
  return fetch(`${base}/v1/places/${id}`, { method: 'DELETE', headers });
}
