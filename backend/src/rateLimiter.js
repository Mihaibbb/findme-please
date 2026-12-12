// Token bucket per client address. A rate of 0 disables limiting.

export class RateLimiter {
  constructor({ now, ratePerSec = 20, burst = 60, maxClients = 100_000 } = {}) {
    this.now = now ?? Date.now;
    this.rate = ratePerSec;
    this.burst = burst;
    this.maxClients = maxClients;
    this.buckets = new Map(); // address -> { tokens, t }, least recently seen first
  }

  // Returns { ok: true } or { ok: false, retryAfter: <whole seconds> }.
  take(address) {
    if (!(this.rate > 0)) return { ok: true };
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

  // Forget clients whose bucket has refilled completely.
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
