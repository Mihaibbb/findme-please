// Run with:  node --test backend/tools/test/   (from the repository root)
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  DEFAULT_OUT, DEFAULT_VENUE, MINIMUM_SHOWN, checkCoherence, generateAll, loadPlaces, makeRandom,
} from '../generate-demo-data.js';

const venue = JSON.parse(readFileSync(DEFAULT_VENUE, 'utf8'));
const generated = generateAll(venue);
const byName = Object.fromEntries(generated.map((g) => [g.fileName, g.dataset]));
const halo = byName['demo-halo-1-zi.json'];
const nibiru = byName['demo-nibiru-3-zile.json'];

test('the same seed gives byte-identical output', () => {
  const again = generateAll(venue);
  assert.equal(JSON.stringify(again), JSON.stringify(generated));
});

test('the files committed for the Regie are what the generator writes now', () => {
  for (const { fileName, dataset } of generated) {
    const committed = readFileSync(join(DEFAULT_OUT, fileName), 'utf8');
    assert.equal(committed, JSON.stringify(dataset) + '\n', `${fileName} is stale: run node backend/tools/generate-demo-data.js`);
  }
});

test('the random generator is deterministic and spread over [0, 1)', () => {
  const a = makeRandom(7);
  const b = makeRandom(7);
  const values = Array.from({ length: 1000 }, () => a.next());
  assert.deepEqual(values, Array.from({ length: 1000 }, () => b.next()));
  assert.ok(values.every((v) => v >= 0 && v < 1));
  const mean = values.reduce((x, y) => x + y, 0) / values.length;
  assert.ok(Math.abs(mean - 0.5) < 0.05);
});

test('sizes of the two data sets', () => {
  assert.equal(halo.days.length, 1);
  assert.equal(halo.festival.uniqueAttendance, 3600);
  assert.equal(halo.days[0].attendance, 3600);
  assert.equal(nibiru.days.length, 3);
  assert.equal(nibiru.festival.uniqueAttendance, 25000);
  for (const day of nibiru.days) assert.ok(day.attendance > 12000 && day.attendance <= 25000);
  // About 25.000 persons in the groups too.
  assert.equal(nibiru.festival.groups.reduce((n, g) => n + g.persons, 0), 25000);
});

test('both data sets are coherent', () => {
  assert.deepEqual(checkCoherence(halo), []);
  assert.deepEqual(checkCoherence(nibiru), []);
});

test('people present never exceed attendance, the peak is inside the day, the ends are quiet', () => {
  for (const dataset of [halo, nibiru]) {
    for (const day of dataset.days) {
      assert.ok(Math.max(...day.present) <= day.attendance);
      assert.ok(day.peakBucket > 2 && day.peakBucket < day.present.length - 3);
      assert.equal(day.present.at(-1), 0, 'everyone has left at closing time');
      assert.ok(day.present[0] < day.attendance / 20, 'a quiet start');
    }
  }
});

test('the demo has cells under the privacy threshold and cells over it', () => {
  const day = halo.days[0];
  const counts = day.heat.flat();
  assert.ok(counts.some((n) => n > 0 && n < MINIMUM_SHOWN), 'some cell shows "sub 10"');
  assert.ok(counts.some((n) => n >= 100), 'some cell is crowded');
});

test('the groups: bands 1, 2, 3–5 and 6+ count persons', () => {
  for (const day of [...halo.days, ...nibiru.days]) {
    assert.deepEqual(day.groups.map((g) => g.label), ['1', '2', '3–5', '6+']);
    assert.equal(day.groups.reduce((n, g) => n + g.persons, 0), day.attendance);
    assert.equal(day.groups[0].persons, day.groups[0].groups);
    assert.equal(day.groups[1].persons, day.groups[1].groups * 2);
  }
});

test('campaign funnels are monotonic and sent to people who were inside', () => {
  for (const day of [...halo.days, ...nibiru.days]) {
    assert.ok(day.campaigns.length >= 3);
    for (const c of day.campaigns) {
      assert.ok(c.delivered >= c.shown && c.shown >= c.opened && c.opened >= c.conversions && c.conversions >= 0);
      assert.ok(c.delivered <= c.audience);
    }
  }
});

test('the file has aggregates only: no person, track, name or code keys', () => {
  const keys = new Set();
  const walk = (value) => {
    if (Array.isArray(value)) value.forEach(walk);
    else if (value && typeof value === 'object') {
      for (const [key, inner] of Object.entries(value)) { keys.add(key); walk(inner); }
    }
  };
  walk(halo);
  walk(nibiru);
  const allowed = new Set([
    'schema', 'id', 'title', 'label', 'generator', 'seed', 'venue', 'name', 'center', 'outline', 'zones', 'capacity', 'polygon',
    'grid', 'cellMeters', 'rows', 'columns', 'origin', 'cells', 'row', 'column', 'places', 'kind', 'coordinate', 'days',
    'openMinute', 'closeMinute', 'bucketMinutes', 'attendance', 'groupCount', 'present', 'peakPresent', 'peakBucket',
    'occupancy', 'heat', 'placeStats', 'placeId', 'visits', 'dwellMeanMinutes', 'flows', 'from', 'to', 'count', 'groups',
    'persons', 'campaigns', 'body', 'sentMinute', 'audience', 'delivered', 'shown', 'opened', 'conversions',
    'festival', 'uniqueAttendance', 'dayCount',
  ]);
  assert.deepEqual([...keys].filter((k) => !allowed.has(k)), []);
});

test('places: the table is used until the venue file has a "places" key, then the file wins', () => {
  const bare = { ...venue };
  delete bare.places; // the key may have landed in the plan file since; the table is still tested
  const fromTable = loadPlaces(bare);
  assert.deepEqual(fromTable.filter((p) => p.kind === 'stage').map((p) => p.id), venue.zones.map((z) => z.id), 'the stages are the halls');
  for (const kind of ['food', 'bar', 'toilets', 'medical', 'entrance']) assert.ok(fromTable.some((p) => p.kind === kind), kind);
  assert.equal(fromTable.filter((p) => p.kind === 'bar').length, 2);

  const withKey = {
    ...venue,
    places: [
      { id: 'court', name: 'Food court', kind: 'foodCourt', coordinate: [44.4765, 26.0625] },
      { id: 'door', name: 'Poarta', kind: 'entrance', coordinate: { latitude: 44.4768, longitude: 26.0622 } },
      { id: 'parking', name: 'Parcare', kind: 'parking', coordinate: [44.47633, 26.06182] },
    ],
  };
  const fromFile = loadPlaces(withKey);
  assert.deepEqual(fromFile.map((p) => p.id).sort(), ['aura', 'court', 'door', 'glow', 'nexus']);
  assert.ok(!fromFile.some((p) => p.id === 'parking'), 'a parking lot is not a stop');
  assert.equal(fromFile.find((p) => p.id === 'door').coordinate[1], 26.0622);
});

test('the venue outline and halls come from the plan file', () => {
  assert.deepEqual(halo.venue.outline, venue.outline);
  assert.deepEqual(halo.venue.zones.map((z) => z.id), venue.zones.map((z) => z.id));
  assert.equal(halo.label, 'date demo');
});

test('checkCoherence catches each broken rule', () => {
  const copy = () => structuredClone(halo);
  const broken = [
    ['present above attendance', (d) => { d.days[0].present[20] = d.days[0].attendance + 1; }],
    ['places not the curve', (d) => { d.days[0].occupancy[0][10] += 1; }],
    ['cells not the curve', (d) => { d.days[0].heat[10][0] += 1; }],
    ['groups not attendance', (d) => { d.days[0].groups[0].persons += 1; }],
    ['funnel grows', (d) => { d.days[0].campaigns[0].opened = d.days[0].campaigns[0].shown + 1; }],
    ['campaign to more than were inside', (d) => { d.days[0].campaigns[0].audience += 1; }],
    ['flows not visits', (d) => { d.days[0].flows[0].count += 1; }],
    ['entrances not attendance', (d) => { d.days[0].placeStats.find((s) => s.placeId === 'entrance-main').visits += 1; }],
  ];
  for (const [name, mutate] of broken) {
    const dataset = copy();
    mutate(dataset);
    assert.notDeepEqual(checkCoherence(dataset), [], name);
  }
});
