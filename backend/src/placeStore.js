// Named places in the venue, defined by the organizer. Each place covers a
// set of grid cells; its crowd count is read from the CrowdStore.

export const CATEGORIES = Object.freeze(['restaurant', 'bar', 'stage', 'entrance', 'toilets', 'medical', 'other']);
export const PLACE_ID_RE = /^[0-9a-f]{16}$/;
const CELL_RE = /^(-?[0-9]{1,7}):(-?[0-9]{1,8})$/;
// C0 and C1 control characters, line and paragraph separators.
// eslint-disable-next-line no-control-regex
const CONTROL_RE = /[\u0000-\u001f\u007f-\u009f\u2028\u2029]/;

export const MAX_NAME_CHARS = 60;
export const MAX_CELLS = 400;

// Validates a place body and returns its stored form (cells canonical and
// without duplicates). On the first bad field it calls `fail(word)`, which
// must throw.
export function validatePlace(doc, fail) {
  if (doc === null || typeof doc !== 'object' || Array.isArray(doc)) fail('place');
  const { name, category, lat, lon, radiusM, cells } = doc;
  if (
    typeof name !== 'string' ||
    [...name].length < 1 ||
    [...name].length > MAX_NAME_CHARS ||
    name.trim() === '' ||
    CONTROL_RE.test(name)
  ) {
    fail('name');
  }
  if (typeof category !== 'string' || !CATEGORIES.includes(category)) fail('category');
  if (typeof lat !== 'number' || !Number.isFinite(lat) || lat < -90 || lat > 90) fail('lat');
  if (typeof lon !== 'number' || !Number.isFinite(lon) || lon < -180 || lon > 180) fail('lon');
  if (!Number.isInteger(radiusM) || radiusM < 10 || radiusM > 500) fail('radius');
  if (!Array.isArray(cells) || cells.length < 1 || cells.length > MAX_CELLS) fail('cells');
  const canonical = [];
  const seen = new Set();
  for (const c of cells) {
    const m = typeof c === 'string' ? CELL_RE.exec(c) : null;
    if (!m) fail('cell');
    const key = `${Number(m[1]) + 0}:${Number(m[2]) + 0}`;
    if (!seen.has(key)) {
      seen.add(key);
      canonical.push(key);
    }
  }
  return { name, category, lat, lon, radiusM, cells: canonical };
}

export class PlaceStore {
  constructor({ crowd, max = 200 } = {}) {
    this.crowd = crowd;
    this.max = max;
    this.places = new Map(); // id -> place
  }

  // Creates or replaces. Returns false if the cap stops a new place.
  put(id, place) {
    if (!this.places.has(id) && this.places.size >= this.max) return false;
    this.places.set(id, { id, ...place });
    return true;
  }

  // For undoing a change that could not be saved.
  snapshot() {
    return new Map(this.places);
  }

  restore(snapshot) {
    this.places = new Map(snapshot);
  }

  // Returns true if a place was removed.
  delete(id) {
    return this.places.delete(id);
  }

  get size() {
    return this.places.size;
  }

  all() {
    return [...this.places.values()];
  }

  // Places with their live counts, by name then ID. Counts below minCount
  // are reported as 0.
  withCounts(minCount) {
    this.crowd.sweep();
    return this.all()
      .sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : a.id < b.id ? -1 : 1))
      .map((p) => {
        let count = 0;
        for (const key of p.cells) count += this.crowd.cells.get(key)?.tokens.size ?? 0;
        return { ...p, cells: [...p.cells], count: count >= minCount ? count : 0 };
      });
  }
}
