// Optional persistence of places and unexpired announcements as one JSON
// file. Every write goes to a temporary file in the same directory, is
// flushed, then renamed over the old file, so a crash leaves either the old
// or the new content. Log lines never include the file's content.

import fs from 'node:fs';
import path from 'node:path';
import { PLACE_ID_RE, validatePlace } from './placeStore.js';
import { verifyAnnouncement } from './organizer.js';

const FORMAT = 1;

export class DataFile {
  constructor({ file, log = console.log } = {}) {
    this.file = file;
    this.log = log;
  }

  // Returns { places: [{ id, ...place }], announcements: [verified] }.
  // Announcements are verified again with `publicKey` at `nowMs`; without a
  // key they are dropped. A missing or unreadable file gives empty lists; a
  // file that cannot be parsed is first renamed to <file>.corrupt-<nowMs>.
  load({ publicKey, nowMs }) {
    const empty = { places: [], announcements: [] };
    let text;
    try {
      text = fs.readFileSync(this.file, 'utf8');
    } catch (err) {
      this.log(err?.code === 'ENOENT' ? 'data file not found, starting empty' : `data file unreadable (${err?.code ?? 'error'}), starting empty`);
      return empty;
    }
    let doc;
    try {
      doc = JSON.parse(text);
    } catch {
      doc = null;
    }
    if (
      doc === null ||
      typeof doc !== 'object' ||
      doc.v !== FORMAT ||
      !Array.isArray(doc.places) ||
      !Array.isArray(doc.announcements)
    ) {
      // Keep the unreadable file for the operator; the next change would
      // otherwise overwrite it.
      const kept = `${this.file}.corrupt-${nowMs}`;
      try {
        fs.renameSync(this.file, kept);
        this.log(`data file corrupt, kept as ${path.basename(kept)}, starting empty`);
      } catch (err) {
        this.log(`data file corrupt and could not be moved aside (${err?.code ?? 'error'}), starting empty`);
      }
      return empty;
    }
    const places = [];
    for (const p of doc.places) {
      try {
        if (p === null || typeof p !== 'object' || typeof p.id !== 'string' || !PLACE_ID_RE.test(p.id)) continue;
        places.push({
          id: p.id,
          ...validatePlace(p, () => {
            throw new Error('place');
          }),
        });
      } catch {
        // Skip one bad entry, keep the rest.
      }
    }
    const announcements = [];
    if (publicKey) {
      for (const a of doc.announcements) {
        try {
          announcements.push(verifyAnnouncement(a?.parts, publicKey, nowMs));
        } catch {
          // Expired or not valid any more.
        }
      }
    }
    return { places, announcements };
  }

  save({ places, announcements }) {
    const doc = {
      v: FORMAT,
      places: places.map(({ id, name, category, lat, lon, radiusM, cells }) => ({ id, name, category, lat, lon, radiusM, cells })),
      announcements: announcements.map((a) => ({ id: a.id, parts: a.parts.map((b) => b.toString('base64')) })),
    };
    const dir = path.dirname(this.file);
    const tmp = path.join(dir, `.${path.basename(this.file)}.${process.pid}.tmp`);
    try {
      const fd = fs.openSync(tmp, 'w', 0o600);
      try {
        fs.writeFileSync(fd, JSON.stringify(doc));
        fs.fsyncSync(fd);
      } finally {
        fs.closeSync(fd);
      }
      fs.renameSync(tmp, this.file);
      return true;
    } catch (err) {
      this.log(`data file write failed (${err?.code ?? 'error'})`);
      try {
        fs.unlinkSync(tmp);
      } catch {
        // Nothing to clean up.
      }
      return false;
    }
  }
}
