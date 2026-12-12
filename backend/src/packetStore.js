// In-memory store of opaque packets per group tag.
//
// `tags` is a Map whose insertion order is "least recently posted first":
// a tag is re-inserted on every post, so when the tag limit is reached the
// tag that has been quiet the longest is dropped. Each tag holds its packets
// in receive order (oldest first).
//
// A packet is stored once per tag (docs/DECISIONS.md 73). Two packets are the
// same when their bytes are equal except bit 0 of the first byte, the
// "uploaded by a bridge" flag of docs/WIRE_FORMAT.md section 7. A copy with the
// flag set that arrives after a stored one is dropped. A copy with the flag
// clear (the sender's own upload) that arrives after a stored bridged copy
// replaces it, at the end of the list with its own receive time. Phones that
// already fetched the bridged copy get it once more and drop it by message ID;
// the rule keeps the sender's own copy, so a later phone-side rule can tell
// who publishes itself.
//
// Memory: the lookup key of a packet is a 16-byte hash, not the packet (see
// `key`), and the replaced copy is removed from the list at once, so a tag
// never holds more than maxPerTag entries. backend/README.md, "What it
// stores", has the measured cost per packet.

import { createHash } from 'node:crypto';

const BRIDGED = 0x01;
const KEY_BYTES = 16;

// Equal bytes, ignoring bit 0 of the first byte.
function sameButFlag(a, b) {
  if (a.length !== b.length || ((a[0] ^ b[0]) & ~BRIDGED) !== 0) return false;
  for (let i = 1; i < a.length; i++) if (a[i] !== b[i]) return false;
  return true;
}

class TagPackets {
  constructor() {
    this.entries = []; // { t, data, key }, oldest first
    this.byKey = new Map(); // key -> entry
  }
}

export class PacketStore {
  constructor({ now, ttlMs = 600_000, maxPerTag = 500, maxTags = 5000, maxPerResponse = 500 } = {}) {
    this.now = now ?? Date.now;
    this.ttlMs = ttlMs;
    this.maxPerTag = maxPerTag;
    this.maxTags = maxTags;
    this.maxPerResponse = maxPerResponse;
    this.tags = new Map();
  }

  // Stores `bytes` under `tag`. Returns 'stored', 'replaced' (a bridged copy
  // gave way to this self-published one) or 'duplicate' (nothing stored).
  // `admit`, if given, is asked just before a packet that adds an entry is
  // stored (not for a duplicate, not for a replacement, which keeps the count);
  // when it returns false nothing is stored and the result is 'refused'.
  add(tag, bytes, admit) {
    const t = this.now();
    let packets = this.tags.get(tag);
    if (packets) {
      this.tags.delete(tag);
      // Only unexpired packets count as already stored.
      this.#trim(packets, t - this.ttlMs);
    } else {
      if (this.tags.size >= this.maxTags) this.sweep();
      while (this.tags.size >= this.maxTags) {
        this.tags.delete(this.tags.keys().next().value);
      }
      packets = new TagPackets();
    }
    this.tags.set(tag, packets);

    const key = this.constructor.key(bytes);
    const existing = packets.byKey.get(key);
    let outcome = 'stored';
    if (existing) {
      // Two different packets with the same key (not expected, 2^-128): the
      // later one is dropped, as if it were a copy. Nothing is merged or
      // replaced on the strength of the hash alone.
      if (!sameButFlag(existing.data, bytes)) return 'duplicate';
      const bridged = (bytes[0] & BRIDGED) !== 0;
      const storedBridged = (existing.data[0] & BRIDGED) !== 0;
      if (bridged || !storedBridged) return 'duplicate';
      packets.entries.splice(packets.entries.indexOf(existing), 1);
      outcome = 'replaced';
    }
    if (outcome === 'stored' && admit && !admit()) return 'refused';
    // An exactly-sized allocation of its own: Buffer.from would take a slice
    // of Node's shared 8 KB pool and keep the whole pool page alive.
    const data = Buffer.allocUnsafeSlow(bytes.length);
    data.set(bytes);
    const entry = { t, data, key };
    packets.entries.push(entry);
    packets.byKey.set(key, entry);
    while (packets.entries.length > this.maxPerTag) this.#dropFirst(packets);
    return outcome;
  }

  // Packets received at or after `since`, oldest first. If more than
  // maxPerResponse match, the most recent ones are returned.
  list(tag, since) {
    const packets = this.tags.get(tag);
    if (!packets) return [];
    this.#prune(tag, packets, this.now() - this.ttlMs);
    const entries = packets.entries;
    let start = entries.length;
    while (start > 0 && entries[start - 1].t >= since) start--;
    start = Math.max(start, entries.length - this.maxPerResponse);
    return entries.slice(start).map((e) => e.data);
  }

  sweep() {
    const cutoff = this.now() - this.ttlMs;
    for (const [tag, packets] of this.tags) this.#prune(tag, packets, cutoff);
  }

  get tagCount() {
    return this.tags.size;
  }

  get packetCount() {
    let n = 0;
    for (const packets of this.tags.values()) n += packets.entries.length;
    return n;
  }

  // The identity of a packet: the first 16 bytes of the SHA-256 of its bytes
  // with the bridged flag cleared, as a 16-character binary string (one
  // character per byte). A string as long as the packet would cost up to 272
  // bytes of V8 heap per packet; this costs 32. Two different packets share a
  // key with probability 2^-128 per pair, so nobody can build a packet that
  // hides another one; if it ever happened, the later packet would be dropped
  // as a duplicate (see backend/README.md, "What it stores").
  static key(bytes) {
    if (bytes.length === 0) return '';
    const hash = createHash('sha256');
    hash.update(Uint8Array.of(bytes[0] & ~BRIDGED));
    hash.update(bytes.subarray(1));
    return hash.digest().toString('latin1', 0, KEY_BYTES);
  }

  #dropFirst(packets) {
    const e = packets.entries.shift();
    if (packets.byKey.get(e.key) === e) packets.byKey.delete(e.key);
  }

  #trim(packets, cutoff) {
    const entries = packets.entries;
    while (entries.length > 0 && entries[0].t < cutoff) this.#dropFirst(packets);
  }

  #prune(tag, packets, cutoff) {
    this.#trim(packets, cutoff);
    if (packets.entries.length === 0) this.tags.delete(tag);
  }
}
