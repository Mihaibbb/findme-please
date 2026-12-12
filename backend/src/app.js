// Wires the stores, the rate limiter and the router into an HTTP server.

import http from 'node:http';
import { DEFAULTS } from './config.js';
import { PacketStore } from './packetStore.js';
import { CrowdStore } from './crowdStore.js';
import { RateLimiter } from './rateLimiter.js';
import { AnnouncementStore } from './announcementStore.js';
import { PlaceStore } from './placeStore.js';
import { History } from './history.js';
import { DataFile } from './dataFile.js';
import { publicKeyFromHex } from './organizer.js';
import { createHandler } from './router.js';

const SWEEP_INTERVAL_MS = 5_000;

export function createApp(options = {}) {
  const config = { ...DEFAULTS, ...options.config };
  const now = options.now ?? Date.now;

  const packets = new PacketStore({ now });
  const crowd = new CrowdStore({ now });
  const limiter = new RateLimiter({ now, ratePerSec: config.ratePerSec, burst: config.rateBurst });
  // Group tags are already canonical (16 lowercase hex), so they are used as
  // they are.
  const tagLimiter = new RateLimiter({
    now,
    ratePerSec: config.tagRatePerSec,
    burst: config.tagRateBurst,
    keyOf: (tag) => tag,
  });
  const announcements = new AnnouncementStore({ now });
  const places = new PlaceStore({ crowd });
  const history = new History({
    now,
    read: () => {
      crowd.sweep();
      return crowd.tokenCount;
    },
  });
  const organizerKey = publicKeyFromHex(config.organizerPubkey);

  // Places and unexpired announcements survive a restart when a data file
  // is configured.
  const dataFile = config.dataFile ? new DataFile({ file: config.dataFile, log: options.log ?? console.log }) : null;
  if (dataFile) {
    const saved = dataFile.load({ publicKey: organizerKey, nowMs: now() });
    for (const p of saved.places) places.put(p.id, p);
    for (const a of saved.announcements) announcements.add(a);
  }
  function persist() {
    if (!dataFile) return true;
    return dataFile.save({ places: places.all(), announcements: announcements.list() });
  }

  const server = http.createServer(
    {
      headersTimeout: config.headersTimeoutMs,
      requestTimeout: config.headersTimeoutMs + config.bodyTimeoutMs + 5_000,
      connectionsCheckingInterval: Math.min(1_000, config.headersTimeoutMs),
      maxHeaderSize: 16 * 1024,
    },
    createHandler({ config, packets, crowd, limiter, tagLimiter, announcements, places, history, organizerKey, persist, now }),
  );
  server.keepAliveTimeout = 5_000;
  server.on('clientError', (err, socket) => {
    if (socket.writable && !socket.writableEnded) {
      const body = '{"error":"bad_request"}';
      socket.end(
        'HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Type: application/json\r\n' +
          `Content-Length: ${body.length}\r\n\r\n${body}`,
      );
    } else {
      socket.destroy();
    }
  });

  function sweep() {
    packets.sweep();
    crowd.sweep();
    limiter.sweep();
    tagLimiter.sweep();
    announcements.sweep();
    history.tick();
  }

  let timer = null;

  return {
    config,
    server,
    packets,
    crowd,
    limiter,
    tagLimiter,
    announcements,
    places,
    history,
    organizerEnabled: organizerKey !== null,
    sweep,
    listen(port = config.port, host = config.host) {
      return new Promise((resolve, reject) => {
        server.once('error', reject);
        server.listen(port, host, () => {
          server.off('error', reject);
          if (!timer) {
            history.tick();
            timer = setInterval(sweep, SWEEP_INTERVAL_MS);
            timer.unref();
          }
          resolve(server.address().port);
        });
      });
    },
    close() {
      clearInterval(timer);
      timer = null;
      return new Promise((resolve) => {
        server.close(() => resolve());
        server.closeIdleConnections();
      });
    },
  };
}
