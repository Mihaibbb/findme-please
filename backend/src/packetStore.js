// In-memory store of opaque packets per group tag.
//
// `tags` is a Map whose insertion order is "least recently posted first":
// a tag is re-inserted on every post, so when the tag limit is reached the
// tag that has been quiet the longest is dropped. Each tag holds its packets
// in receive order (oldest first).
//
// A packet is stored once per tag (docs/DECISIONS.md 55). Two packets are the
// same when their bytes are equal except bit 0 of the first byte, the
// "uploaded by a bridge" flag of docs/WIRE_FORMAT.md section 7. A copy with the
// flag set that arrives after a stored one is dropped. A copy with the flag
// clear (the sender's own upload) that arrives after a stored bridged copy
// replaces it, at the end of the list with its own receive time. Phones that
// already fetched the bridged copy get it once more and drop it by message ID;
// the rule keeps the sender's own copy, so a later phone-side rule can tell
// who publishes itself. The replaced entry stays in the list as an empty slot
// until it reaches the front; there is at most one per live packet.

const BRIDGED = 0x01;

class TagPackets {
  constructor() {
    this.entries = []; // { t, data, key, dead }
    this.byKey = new Map(); // key -> live entry
    this.live = 0;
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
  add(tag, bytes) {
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

    const key = PacketStore.key(bytes);
    const existing = packets.byKey.get(key);
    let outcome = 'stored';
    if (existing) {
      const bridged = (bytes[0] & BRIDGED) !== 0;
      const storedBridged = (existing.data[0] & BRIDGED) !== 0;
      if (bridged || !storedBridged) return 'duplicate';
      existing.dead = true;
      existing.data = null;
      existing.key = null; // #dropFirst returns early for a dead slot and never reads it
      packets.live--;
      outcome = 'replaced';
    }
    // An exactly-sized allocation of its own: Buffer.from would take a slice
    // of Node's shared 8 KB pool and keep the whole pool page alive.
    const data = Buffer.allocUnsafeSlow(bytes.length);
    data.set(bytes);
    const entry = { t, data, key, dead: false };
    packets.entries.push(entry);
    packets.byKey.set(key, entry);
    packets.live++;
    while (packets.live > this.maxPerTag) this.#dropFirst(packets);
    while (packets.entries.length > 0 && packets.entries[0].dead) packets.entries.shift();
    return outcome;
  }

  // Packets received at or after `since`, oldest first. If more than
  // maxPerResponse match, the most recent ones are returned.
  list(tag, since) {
    const packets = this.tags.get(tag);
    if (!packets) return [];
    this.#prune(tag, packets, this.now() - this.ttlMs);
    const out = [];
    const entries = packets.entries;
    for (let i = entries.length - 1; i >= 0 && out.length < this.maxPerResponse; i--) {
      const e = entries[i];
      if (e.t < since) break;
      if (!e.dead) out.push(e.data);
    }
    return out.reverse();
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
    for (const packets of this.tags.values()) n += packets.live;
    return n;
  }

  // The identity of a packet: its bytes with the bridged flag cleared. A binary
  // string, one character per byte, so equal keys mean equal bytes.
  static key(bytes) {
    if (bytes.length === 0) return '';
    const rest = Buffer.from(bytes.buffer, bytes.byteOffset + 1, bytes.length - 1);
    return String.fromCharCode(bytes[0] & ~BRIDGED) + rest.toString('latin1');
  }

  #dropFirst(packets) {
    const e = packets.entries.shift();
    if (e.dead) return;
    packets.live--;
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
