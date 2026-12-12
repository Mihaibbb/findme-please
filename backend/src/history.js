// One sample per clock minute of a single number (the active crowd tokens),
// kept for the last 60 minutes. `tick` is called by the periodic sweep and
// before stats are read; a minute in which it was never called has no
// sample (nothing is invented for it).

export class History {
  constructor({ now, read, minutes = 60 } = {}) {
    this.now = now ?? Date.now;
    this.read = read;
    this.minutes = minutes;
    this.samples = []; // { t: start of the minute in ms, activeTokens }, oldest first
  }

  tick() {
    const t = this.now();
    const minute = Math.floor(t / 60_000) * 60_000;
    const last = this.samples[this.samples.length - 1];
    if (!last || minute > last.t) this.samples.push({ t: minute, activeTokens: this.read() });
    const cutoff = minute - (this.minutes - 1) * 60_000;
    while (this.samples.length > 0 && this.samples[0].t < cutoff) this.samples.shift();
  }

  list() {
    return this.samples.map((s) => ({ ...s }));
  }
}
