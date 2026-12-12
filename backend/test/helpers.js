import net from 'node:net';
import { createApp } from '../src/app.js';

export const T0 = 1_700_000_000_000;

// Starts a server on a free port with a manual clock.
export async function startServer(config = {}) {
  const clock = { t: T0 };
  const app = createApp({
    config: { ratePerSec: 1000, rateBurst: 100_000, minCount: 1, ...config },
    now: () => clock.t,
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
