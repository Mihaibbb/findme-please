// In-memory store of opaque packets per group tag.
//
// `tags` is a Map whose insertion order is "least recently posted first":
// a tag is re-inserted on every post, so when the tag limit is reached the
// tag that has been quiet the longest is dropped. Each tag holds its packets
// in receive order (oldest first).

export class PacketStore {
  constructor({ now, ttlMs = 600_000, maxPerTag = 500, maxTags = 5000, maxPerResponse = 500 } = {}) {
    this.now = now ?? Date.now;
    this.ttlMs = ttlMs;
    this.maxPerTag = maxPerTag;
    this.maxTags = maxTags;
    this.maxPerResponse = maxPerResponse;
    this.tags = new Map();
  }

  add(tag, bytes) {
    const t = this.now();
    let list = this.tags.get(tag);
    if (list) {
      this.tags.delete(tag);
    } else {
      if (this.tags.size >= this.maxTags) this.sweep();
      while (this.tags.size >= this.maxTags) {
        this.tags.delete(this.tags.keys().next().value);
      }
      list = [];
    }
    this.tags.set(tag, list);
    // An exactly-sized allocation of its own: Buffer.from would take a slice
    // of Node's shared 8 KB pool and keep the whole pool page alive.
    const data = Buffer.allocUnsafeSlow(bytes.length);
    data.set(bytes);
    list.push({ t, data });
    while (list.length > this.maxPerTag) list.shift();
  }

  // Packets received at or after `since`, oldest first. If more than
  // maxPerResponse match, the most recent ones are returned.
  list(tag, since) {
    const list = this.tags.get(tag);
    if (!list) return [];
    this.#prune(tag, list, this.now() - this.ttlMs);
    let start = list.length;
    while (start > 0 && list[start - 1].t >= since) start--;
    start = Math.max(start, list.length - this.maxPerResponse);
    return list.slice(start).map((p) => p.data);
  }

  sweep() {
    const cutoff = this.now() - this.ttlMs;
    for (const [tag, list] of this.tags) this.#prune(tag, list, cutoff);
  }

  get tagCount() {
    return this.tags.size;
  }

  get packetCount() {
    let n = 0;
    for (const list of this.tags.values()) n += list.length;
    return n;
  }

  #prune(tag, list, cutoff) {
    let drop = 0;
    while (drop < list.length && list[drop].t < cutoff) drop++;
    if (drop > 0) list.splice(0, drop);
    if (list.length === 0) this.tags.delete(tag);
  }
}
