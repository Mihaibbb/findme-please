// Token buckets: one per client address, and one per group tag on the packet
// routes (see app.js). A rate of 0 disables limiting.

import net from 'node:net';

// The key a client address is limited under. IPv4-mapped IPv6 addresses
// (::ffff:a.b.c.d) count as the IPv4 address; other IPv6 addresses count
// as their /64 prefix, since one subscriber usually controls a whole /64.
// Anything that does not parse is used as it is.
export function rateKey(address) {
  try {
    if (typeof address !== 'string') return String(address);
    const bare = address.split('%')[0];
    if (!bare.includes(':') || !net.isIPv6(bare)) return address;
    let text = bare;
    if (text.includes('.')) {
      // Dotted tail ("::ffff:1.2.3.4"): turn it into two hex groups.
      const cut = text.lastIndexOf(':');
      const [a, b, c, d] = text.slice(cut + 1).split('.').map(Number);
      text = `${text.slice(0, cut + 1)}${((a << 8) | b).toString(16)}:${((c << 8) | d).toString(16)}`;
    }
    const halves = text.split('::');
    const head = halves[0] ? halves[0].split(':') : [];
    const tail = halves.length > 1 && halves[1] ? halves[1].split(':') : [];
    const groups = [...head, ...Array(Math.max(0, 8 - head.length - tail.length)).fill('0'), ...tail].map((g) => parseInt(g, 16));
    if (groups.length !== 8 || groups.some((g) => !Number.isInteger(g))) return address;
    if (groups.slice(0, 5).every((g) => g === 0) && groups[5] === 0xffff) {
      return `${groups[6] >> 8}.${groups[6] & 255}.${groups[7] >> 8}.${groups[7] & 255}`;
    }
    return `${groups.slice(0, 4).map((g) => g.toString(16)).join(':')}::/64`;
  } catch {
    return String(address);
  }
}

export class RateLimiter {
  // `keyOf` maps what is passed to take() to the bucket key; by default a
  // client address is folded with rateKey(). `maxClients` caps the table: when
  // it is full, the least recently seen bucket is dropped.
  constructor({ now, ratePerSec = 300, burst = 600, maxClients = 100_000, keyOf = rateKey } = {}) {
    this.now = now ?? Date.now;
    this.keyOf = keyOf;
    this.rate = ratePerSec;
    this.burst = burst;
    this.maxClients = maxClients;
    this.buckets = new Map(); // address -> { tokens, t }, least recently seen first
  }

  // Returns { ok: true } or { ok: false, retryAfter: <whole seconds> }.
  // retryAfter is the time until one token is back, rounded up, at least 1.
  take(rawAddress) {
    if (!(this.rate > 0)) return { ok: true };
    const address = this.keyOf(rawAddress);
    const t = this.now();
    let b = this.buckets.get(address);
    if (b) {
      this.buckets.delete(address);
      b.tokens = this.#level(b, t);
      b.t = t;
    } else {
      while (this.buckets.size >= this.maxClients) {
        this.buckets.delete(this.buckets.keys().next().value);
      }
      b = { tokens: this.burst, t };
    }
    this.buckets.set(address, b);
    if (b.tokens >= 1) {
      b.tokens -= 1;
      return { ok: true };
    }
    return { ok: false, retryAfter: Math.max(1, Math.ceil((1 - b.tokens) / this.rate)) };
  }

  // Forget buckets that have refilled completely: a new bucket would start
  // full anyway, so nothing is lost.
  sweep() {
    const t = this.now();
    for (const [address, b] of this.buckets) {
      if (this.#level(b, t) >= this.burst) this.buckets.delete(address);
    }
  }

  #level(b, t) {
    const elapsed = Math.max(0, t - b.t) / 1000;
    return Math.min(this.burst, b.tokens + elapsed * this.rate);
  }
}
