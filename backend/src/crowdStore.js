// Anonymous crowd counts per grid cell.
//
// For each token only its latest cell and report time are kept. `tokens`
// is ordered by report time (oldest first; a token is re-inserted when it
// reports), so expiry and the token limit both remove from the front.
// `cells` indexes the live tokens per cell so a query never scans tokens.

export class CrowdStore {
  constructor({ now, ttlMs = 180_000, maxTokens = 200_000 } = {}) {
    this.now = now ?? Date.now;
    this.ttlMs = ttlMs;
    this.maxTokens = maxTokens;
    this.tokens = new Map(); // token -> { key, t }
    this.cells = new Map(); // "row:col" -> { row, col, tokens: Set }
  }

  report(token, row, col) {
    const t = this.now();
    const key = `${row}:${col}`;
    const prev = this.tokens.get(token);
    if (prev) {
      this.tokens.delete(token);
      this.#leave(prev.key, token);
    } else {
      while (this.tokens.size >= this.maxTokens) {
        const [oldest, entry] = this.tokens.entries().next().value;
        this.tokens.delete(oldest);
        this.#leave(entry.key, oldest);
      }
    }
    this.tokens.set(token, { key, t });
    let cell = this.cells.get(key);
    if (!cell) {
      cell = { row, col, tokens: new Set() };
      this.cells.set(key, cell);
    }
    cell.tokens.add(token);
  }

  // Counts for the square row±radius, col±radius.
  query(row, col, radius, minCount) {
    this.sweep();
    const side = 2 * radius + 1;
    const found = [];
    if (this.cells.size < side * side) {
      for (const cell of this.cells.values()) {
        if (Math.abs(cell.row - row) <= radius && Math.abs(cell.col - col) <= radius) found.push(cell);
      }
    } else {
      for (let r = row - radius; r <= row + radius; r++) {
        for (let c = col - radius; c <= col + radius; c++) {
          const cell = this.cells.get(`${r}:${c}`);
          if (cell) found.push(cell);
        }
      }
    }
    let total = 0;
    const cells = [];
    for (const cell of found) {
      const count = cell.tokens.size;
      // `total` is the sum of the counts that are returned. Counting the
      // hidden cells too would let a client solve overlapping squares for a
      // cell below the minimum.
      if (count >= minCount) {
        total += count;
        cells.push({ row: cell.row, col: cell.col, count });
      }
    }
    cells.sort((a, b) => b.count - a.count || a.row - b.row || a.col - b.col);
    return { total, cells: cells.map((c) => ({ cell: `${c.row}:${c.col}`, count: c.count })) };
  }

  sweep() {
    const cutoff = this.now() - this.ttlMs;
    for (const [token, entry] of this.tokens) {
      if (entry.t >= cutoff) break;
      this.tokens.delete(token);
      this.#leave(entry.key, token);
    }
  }

  get tokenCount() {
    return this.tokens.size;
  }

  #leave(key, token) {
    const cell = this.cells.get(key);
    if (!cell) return;
    cell.tokens.delete(token);
    if (cell.tokens.size === 0) this.cells.delete(key);
  }
}
