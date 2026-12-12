// Verified organizer announcements, kept until they expire.
//
// Every stored announcement has passed verifyAnnouncement, so the parts can
// be served to phones as they are. When the cap is reached the announcement
// issued longest ago is dropped to make room.

export class AnnouncementStore {
  constructor({ now, max = 50 } = {}) {
    this.now = now ?? Date.now;
    this.max = max;
    this.items = new Map(); // id -> verified announcement, insertion order
  }

  // For undoing an add() whose change could not be saved.
  snapshot() {
    return new Map(this.items);
  }

  restore(snapshot) {
    this.items = new Map(snapshot);
  }

  has(id) {
    return this.items.has(id);
  }

  // Returns true if it was added, false if the ID was already stored.
  add(announcement) {
    this.sweep();
    if (this.items.has(announcement.id)) return false;
    while (this.items.size >= this.max) {
      const oldest = this.#ordered()[this.items.size - 1];
      this.items.delete(oldest.id);
    }
    this.items.set(announcement.id, announcement);
    return true;
  }

  // Valid now, newest first.
  list() {
    this.sweep();
    return this.#ordered();
  }

  // Removes expired announcements; returns how many went.
  sweep() {
    const t = this.now();
    let removed = 0;
    for (const [id, a] of this.items) {
      if (t >= a.expiresAtMs) {
        this.items.delete(id);
        removed++;
      }
    }
    return removed;
  }

  get size() {
    return this.items.size;
  }

  // Newest issuedAt first; equal times: the one stored later first.
  #ordered() {
    return [...this.items.values()].reverse().sort((a, b) => b.issuedAt - a.issuedAt);
  }
}
