#!/usr/bin/env node
// Demo data generator for the Regie (Tools/regie): the organizer's page with aggregated numbers.
//
//   node tools/generate-demo-data.js [--out <dir>] [--venue <halo-events.json>]
//
// Writes two JSON files, the same every run (fixed seed, no clock, no network, no npm
// dependencies):
//   demo-halo-1-zi.json   one day at HALO Events Center (about 3.600 people)
//   demo-nibiru-3-zile.json  three days with about 25.000 unique people (the plan is still HALO's:
//                            the demo is held there, the numbers are Nibiru's scale)
//
// How the numbers are made, so they agree with each other: groups of people are drawn first
// (sizes 1..10, a person's group never changes), each group picks the days it comes, arrives,
// walks a chain of stops (entrance, then stages, food court, bars, toilets, medical point) and
// leaves. Every figure in the file is COUNTED from that simulation, never typed in:
//   present[k]       people inside at the k-th quarter of an hour of the day
//   occupancy[p][k]  of those, how many are at place p        (sum over p = present[k])
//   heat[k][c]       of those, how many are in grid cell c    (sum over c = present[k])
//   visits, dwell, flows A -> B between consecutive stops
//   groups           persons by group size band (sum = attendance)
//   campaigns        a funnel per campaign, delivered <= present when it was sent
// The file holds aggregates only: no person, no group, no track. `checkCoherence` states the
// rules; the test runs it on both files.

import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
export const DEFAULT_VENUE = resolve(HERE, '../../FriendFinderDemo/Sources/Venue/Resources/halo-events.json');
export const DEFAULT_OUT = resolve(HERE, '../../Tools/regie/Sources/RegieCore/Resources');

export const SCHEMA = 1;
export const BUCKET_MINUTES = 15;
/// The commercial views of the Regie show nothing below this many people (decision 42).
export const MINIMUM_SHOWN = 10;
/// Grid cell of the DEMO heat map. HALO is about 90 m across: the 50 m cell of the phones
/// (decision 38) would leave 4 cells over the whole building. The Regie reads `grid.cellMeters`.
export const DEMO_CELL_METERS = 15;

// ---------------------------------------------------------------------------------------
// PLACES TABLE (demo). The venue file gets a "places" key from another lane; until it has
// one, THIS table is used. Positions are plausible estimates around the three halls (the
// hall positions themselves are an estimate, see "notes" in halo-events.json). Delete the
// table when the file has the key: `loadPlaces` already prefers the file.
const PLACES_TABLE = [
  { id: 'nexus', name: 'Nexus Hall', kind: 'stage', coordinate: [44.476651, 26.062347] },
  { id: 'glow', name: 'Glow LED 360', kind: 'stage', coordinate: [44.476337, 26.062608] },
  { id: 'aura', name: 'Aura Lounge', kind: 'stage', coordinate: [44.47638, 26.062845] },
  { id: 'food-court', name: 'Food court', kind: 'food', coordinate: [44.47648, 26.0625] },
  { id: 'bar-nexus', name: 'Bar Nexus', kind: 'bar', coordinate: [44.4767, 26.0623] },
  { id: 'bar-aura', name: 'Bar Aura', kind: 'bar', coordinate: [44.47629, 26.06288] },
  { id: 'toilets', name: 'Toalete', kind: 'toilets', coordinate: [44.47654, 26.06261] },
  { id: 'medical', name: 'Punct medical', kind: 'medical', coordinate: [44.47642, 26.06269] },
  { id: 'entrance-main', name: 'Intrare principală', kind: 'entrance', coordinate: [44.47683, 26.06215] },
  { id: 'entrance-south', name: 'Intrare sud', kind: 'entrance', coordinate: [44.47618, 26.06269] },
];
// ---------------------------------------------------------------------------------------

const KIND_ALIASES = {
  stage: 'stage', hall: 'stage', scene: 'stage',
  food: 'food', foodcourt: 'food', 'food-court': 'food', restaurant: 'food',
  bar: 'bar',
  toilet: 'toilets', toilets: 'toilets', wc: 'toilets',
  medical: 'medical', firstaid: 'medical', 'first-aid': 'medical',
  entrance: 'entrance', gate: 'entrance', entry: 'entrance',
};

function coordinateOf(raw) {
  if (Array.isArray(raw.coordinate)) return raw.coordinate;
  if (Array.isArray(raw.center)) return raw.center;
  if (raw.coordinate && typeof raw.coordinate.latitude === 'number') return [raw.coordinate.latitude, raw.coordinate.longitude];
  if (typeof raw.latitude === 'number') return [raw.latitude, raw.longitude];
  if (typeof raw.lat === 'number') return [raw.lat, raw.lon ?? raw.lng];
  return null;
}

/// The venue's places: the file's "places" key when it exists, otherwise the table above.
/// The stages are the halls: a hall of the plan that the list lacks is added.
export function loadPlaces(venue) {
  let places;
  if (Array.isArray(venue.places) && venue.places.length > 0) {
    places = venue.places.flatMap((raw) => {
      const kind = KIND_ALIASES[String(raw.kind ?? '').toLowerCase()];
      const coordinate = coordinateOf(raw);
      if (!kind || !coordinate) return []; // car access, parking and the like are not stops here
      return [{ id: String(raw.id), name: String(raw.name), kind, coordinate }];
    });
    for (const zone of venue.zones ?? []) {
      if (!places.some((p) => p.id === zone.id)) {
        places.unshift({ id: zone.id, name: zone.name, kind: 'stage', coordinate: zone.label ?? zone.polygon[0] });
      }
    }
  } else {
    places = PLACES_TABLE.map((p) => ({ ...p }));
  }
  return places;
}

// ---------------------------------------------------------------------------------------
// Random numbers: mulberry32, integers and floats only through these helpers.

export function makeRandom(seed) {
  let state = seed >>> 0;
  const next = () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let t = state;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  const gauss = () => {
    const u = 1 - next();
    return Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * next());
  };
  return {
    next,
    gauss,
    between: (low, high) => low + (high - low) * next(),
    integer: (low, high) => low + Math.floor(next() * (high - low + 1)),
    /// Picks an index by weights.
    pick(weights) {
      let total = 0;
      for (const w of weights) total += w;
      let r = next() * total;
      for (let i = 0; i < weights.length; i++) {
        r -= weights[i];
        if (r < 0) return i;
      }
      return weights.length - 1;
    },
  };
}

// ---------------------------------------------------------------------------------------
// Scenarios.

const GROUP_SIZE_WEIGHTS = [0.3, 0.34, 0.14, 0.1, 0.05, 0.035, 0.02, 0.01, 0.003, 0.002]; // sizes 1..10
export const SIZE_BANDS = [
  { label: '1', low: 1, high: 1 },
  { label: '2', low: 2, high: 2 },
  { label: '3–5', low: 3, high: 5 },
  { label: '6+', low: 6, high: 99 },
];

// What plays where: [from, to, weight] in minutes of the festival day (1080 = 18:00, past 1440
// is after midnight), added over a base weight. `shift` moves a day's programme, `boost`
// makes a stage the evening's main one.
const STAGE_EVENTS = {
  nexus: { base: 1, events: [[1140, 1260, 2], [1260, 1350, 3.5], [1350, 1470, 9], [1470, 1560, 5], [1560, 1680, 2]] },
  glow: { base: 0.8, events: [[1140, 1320, 1.5], [1320, 1410, 4], [1410, 1530, 7], [1530, 1680, 3]] },
  aura: { base: 2, events: [[1200, 1320, 3], [1500, 1680, 5]] },
};
const DEFAULT_STAGE = { base: 1.5, events: [[1320, 1560, 3]] };

const SCENARIOS = [
  {
    id: 'halo-1-zi',
    title: 'HALO Events Center, o zi',
    seed: 20261213,
    uniqueAttendance: 3600,
    open: 1080,
    close: 1620,
    days: [
      { label: 'Sâmbătă', shift: 0, boost: {}, arrivalMean: 1275, arrivalSd: 75, stayMean: 200, stayDeviation: 55 },
    ],
    dayPatterns: [[0]],
    patternWeights: [1],
    campaigns: [
      [1155, 'Happy hour la Bar Nexus', 'Happy hour la Bar Nexus: două băuturi la prețul uneia, până la 20:30.', 'bar-nexus'],
      [1230, 'Meniu food court', 'Food court: meniul zilei cu 20% reducere, în următoarea oră.', 'food-court'],
      [1380, 'Aftermovie Glow', 'Glow LED 360: surpriză de la 23:30, intrare liberă cu aplicația.', 'glow'],
      [1470, 'Ultima rundă', 'Ultima rundă la barul Aura, până la 01:30. Hidratați-vă!', 'bar-aura'],
    ],
  },
  {
    id: 'nibiru-3-zile',
    title: 'Nibiru, 3 zile (planul sălii: HALO)',
    seed: 20261214,
    uniqueAttendance: 25000,
    open: 960,
    close: 1680,
    days: [
      { label: 'Vineri', shift: 0, boost: { nexus: 1 }, arrivalMean: 1230, arrivalSd: 100, stayMean: 230, stayDeviation: 70 },
      { label: 'Sâmbătă', shift: 30, boost: { nexus: 1.3, glow: 1.2 }, arrivalMean: 1250, arrivalSd: 100, stayMean: 250, stayDeviation: 70 },
      { label: 'Duminică', shift: -30, boost: { glow: 1.4, aura: 1.3 }, arrivalMean: 1220, arrivalSd: 110, stayMean: 220, stayDeviation: 70 },
    ],
    // Which days a group comes: every non-empty subset of the three days.
    dayPatterns: [[0], [1], [2], [0, 1], [1, 2], [0, 2], [0, 1, 2]],
    patternWeights: [0.12, 0.14, 0.14, 0.08, 0.12, 0.05, 0.35],
    campaigns: [
      [1065, 'Bun venit la Nibiru', 'Bun venit la Nibiru! Ridică brățara cashless de la intrare și primești un shot gratis.', 'entrance-main'],
      [1230, 'Food court seara', 'Food court: meniu complet cu 15% reducere, între 20:30 și 21:30.', 'food-court'],
      [1410, 'Set surpriză', 'Set surpriză în Glow LED 360 la miezul nopții. Vino cu prietenii!', 'glow'],
    ],
  },
];

const KIND_DWELL = {
  // [minimum, typical, maximum] minutes at one stop
  stage: [20, 40, 75],
  food: [12, 20, 35],
  bar: [8, 14, 25],
  toilets: [3, 5, 9],
  medical: [6, 12, 30],
  entrance: [4, 7, 14],
};
const KIND_SPREAD_METERS = { stage: 13, food: 9, bar: 6, toilets: 4, medical: 3, entrance: 6 };

function stageWeight(place, minute, day) {
  const profile = STAGE_EVENTS[place.id] ?? DEFAULT_STAGE;
  let weight = profile.base;
  for (const [from, to, w] of profile.events) {
    if (minute >= from + day.shift && minute < to + day.shift) weight += w;
  }
  return weight * (day.boost[place.id] ?? 1);
}

function placeWeight(place, minute, day, open) {
  switch (place.kind) {
    case 'stage': return stageWeight(place, minute, day);
    case 'food': {
      const dinner = minute >= 1170 && minute < 1320 ? 3 : 0;
      const lateSnack = minute >= 1500 && minute < 1590 ? 2.5 : 0;
      return 1 + dinner + lateSnack;
    }
    case 'bar': return 2.4 + (minute >= open + 300 ? 1 : 0);
    case 'toilets': return 1.3;
    case 'medical': return 0.02;
    default: return 0;
  }
}

// ---------------------------------------------------------------------------------------
// Local metric grid over the venue.

function makeGrid(venue, places, cellMeters) {
  const points = [...venue.outline, ...places.map((p) => p.coordinate)];
  for (const zone of venue.zones ?? []) points.push(...zone.polygon);
  const lats = points.map((p) => p[0]);
  const lons = points.map((p) => p[1]);
  const metersPerLat = 111320;
  const metersPerLon = 111320 * Math.cos((venue.center[0] * Math.PI) / 180);
  const lat0 = Math.min(...lats) - cellMeters / metersPerLat;
  const lon0 = Math.min(...lons) - cellMeters / metersPerLon;
  const heightMeters = (Math.max(...lats) - lat0) * metersPerLat + cellMeters;
  const widthMeters = (Math.max(...lons) - lon0) * metersPerLon + cellMeters;
  const rows = Math.ceil(heightMeters / cellMeters);
  const columns = Math.ceil(widthMeters / cellMeters);
  const cells = [];
  for (let row = 0; row < rows; row++) {
    for (let column = 0; column < columns; column++) {
      cells.push({
        id: `r${row}c${column}`,
        row,
        column,
        center: [
          round6(lat0 + ((row + 0.5) * cellMeters) / metersPerLat),
          round6(lon0 + ((column + 0.5) * cellMeters) / metersPerLon),
        ],
      });
    }
  }
  return {
    cellMeters,
    rows,
    columns,
    origin: [round6(lat0), round6(lon0)],
    cells,
    toMeters: (coordinate) => [(coordinate[1] - lon0) * metersPerLon, (coordinate[0] - lat0) * metersPerLat],
  };
}

const round6 = (value) => Math.round(value * 1e6) / 1e6;

// ---------------------------------------------------------------------------------------
// The simulation of one scenario.

function drawGroups(random, scenario) {
  const groups = [];
  let remaining = scenario.uniqueAttendance;
  while (remaining > 0) {
    const size = Math.min(remaining, random.pick(GROUP_SIZE_WEIGHTS) + 1);
    const pattern = scenario.dayPatterns[random.pick(scenario.patternWeights)];
    groups.push({ size, days: pattern });
    remaining -= size;
  }
  return groups;
}

function dwellFor(random, kind) {
  const [low, typical, high] = KIND_DWELL[kind];
  // triangular, in whole minutes
  const u = random.next();
  const cut = (typical - low) / (high - low);
  const value = u < cut ? low + Math.sqrt(u * (high - low) * (typical - low)) : high - Math.sqrt((1 - u) * (high - low) * (high - typical));
  return Math.max(low, Math.round(value));
}

/// One group's day: the chain of stops from the entrance to the exit.
function walkGroup(random, group, day, scenario, places, grid, entranceIndexes) {
  const arrival = clamp(Math.round(day.arrivalMean + day.arrivalSd * random.gauss()), scenario.open, scenario.close - 60);
  const stay = Math.max(60, Math.round(day.stayMean + day.stayDeviation * random.gauss()));
  const departure = Math.min(scenario.close, arrival + stay);
  const stops = [];
  let time = arrival;
  let previous = -1;
  while (time < departure) {
    let index;
    if (previous < 0) {
      index = entranceIndexes[random.pick(entranceIndexes.map((i) => (places[i].id.endsWith('main') ? 0.65 : 0.35)))];
    } else {
      const weights = places.map((p, i) => (i === previous ? 0 : placeWeight(p, time, day, scenario.open)));
      index = random.pick(weights);
    }
    const place = places[index];
    let end = time + dwellFor(random, place.kind);
    // A remainder shorter than the shortest stop is part of this one.
    if (end + 3 >= departure) end = departure;
    stops.push({ place: index, start: time, end, cells: spreadCells(random, group.size, place, grid) });
    previous = index;
    time = end;
  }
  return stops;
}

function spreadCells(random, size, place, grid) {
  const [x, y] = grid.toMeters(place.coordinate);
  const spread = KIND_SPREAD_METERS[place.kind];
  const cells = [];
  for (let i = 0; i < size; i++) {
    const column = clamp(Math.floor((x + spread * random.gauss()) / grid.cellMeters), 0, grid.columns - 1);
    const row = clamp(Math.floor((y + spread * random.gauss()) / grid.cellMeters), 0, grid.rows - 1);
    cells.push(row * grid.columns + column);
  }
  return cells;
}

const clamp = (value, low, high) => Math.min(high, Math.max(low, value));

function bandIndex(size) {
  return SIZE_BANDS.findIndex((band) => size >= band.low && size <= band.high);
}

function simulateDay(random, scenario, dayIndex, groups, places, grid) {
  const day = scenario.days[dayIndex];
  const bucketCount = (scenario.close - scenario.open) / BUCKET_MINUTES + 1;
  const entranceIndexes = places.map((p, i) => (p.kind === 'entrance' ? i : -1)).filter((i) => i >= 0);
  const present = new Array(bucketCount).fill(0);
  const occupancy = places.map(() => new Array(bucketCount).fill(0));
  const heat = Array.from({ length: bucketCount }, () => new Array(grid.cells.length).fill(0));
  const visits = new Array(places.length).fill(0);
  const dwellMinutes = new Array(places.length).fill(0);
  const flows = new Map();
  const bandPersons = SIZE_BANDS.map(() => 0);
  const bandGroups = SIZE_BANDS.map(() => 0);
  let attendance = 0;
  let groupCount = 0;

  for (const group of groups) {
    if (!group.days.includes(dayIndex)) continue;
    attendance += group.size;
    groupCount += 1;
    const band = bandIndex(group.size);
    bandPersons[band] += group.size;
    bandGroups[band] += 1;
    const stops = walkGroup(random, group, day, scenario, places, grid, entranceIndexes);
    stops.forEach((stop, i) => {
      visits[stop.place] += group.size;
      dwellMinutes[stop.place] += group.size * (stop.end - stop.start);
      if (i > 0) {
        const key = `${stops[i - 1].place}>${stop.place}`;
        flows.set(key, (flows.get(key) ?? 0) + group.size);
      }
      // The buckets whose instant falls inside [start, end).
      const first = Math.ceil((stop.start - scenario.open) / BUCKET_MINUTES);
      const last = Math.ceil((stop.end - scenario.open) / BUCKET_MINUTES) - 1;
      for (let k = first; k <= last; k++) {
        present[k] += group.size;
        occupancy[stop.place][k] += group.size;
        for (const cell of stop.cells) heat[k][cell] += 1;
      }
    });
  }

  let peakBucket = 0;
  present.forEach((value, k) => { if (value > present[peakBucket]) peakBucket = k; });

  return {
    id: `d${dayIndex + 1}`,
    label: day.label,
    openMinute: scenario.open,
    closeMinute: scenario.close,
    bucketMinutes: BUCKET_MINUTES,
    attendance,
    groupCount,
    present,
    peakPresent: present[peakBucket],
    peakBucket,
    occupancy,
    heat,
    placeStats: places.map((p, i) => ({
      placeId: p.id,
      visits: visits[i],
      dwellMeanMinutes: visits[i] === 0 ? 0 : Math.round((dwellMinutes[i] / visits[i]) * 10) / 10,
    })),
    flows: [...flows.entries()]
      .map(([key, count]) => {
        const [from, to] = key.split('>').map(Number);
        return { from: places[from].id, to: places[to].id, count };
      })
      .sort((a, b) => b.count - a.count || a.from.localeCompare(b.from) || a.to.localeCompare(b.to)),
    groups: SIZE_BANDS.map((band, i) => ({ label: band.label, persons: bandPersons[i], groups: bandGroups[i] })),
    campaigns: [],
  };
}

function makeCampaigns(random, scenario, dayIndex, day) {
  // The same plan on every day, moved by the day's shift.
  const shift = scenario.days[dayIndex].shift;
  return scenario.campaigns.map(([minute, title, body, placeId], i) => {
    const sentMinute = clamp(minute + shift, scenario.open, scenario.close - 60);
    const sentBucket = Math.round((sentMinute - scenario.open) / BUCKET_MINUTES);
    const audience = day.present[sentBucket];
    const delivered = Math.min(audience, Math.round(audience * random.between(0.86, 0.95)));
    const shown = Math.min(delivered, Math.round(delivered * random.between(0.62, 0.82)));
    const opened = Math.min(shown, Math.round(shown * random.between(0.3, 0.55)));
    const conversions = Math.min(opened, Math.round(opened * random.between(0.12, 0.35)));
    return {
      id: `${day.id}-c${i + 1}`,
      title,
      body,
      placeId,
      sentMinute: scenario.open + sentBucket * BUCKET_MINUTES,
      audience,
      delivered,
      shown,
      opened,
      conversions,
    };
  });
}

export function generateScenario(venue, scenario, places, grid) {
  const random = makeRandom(scenario.seed);
  const groups = drawGroups(random, scenario);
  const days = scenario.days.map((_, dayIndex) => simulateDay(random, scenario, dayIndex, groups, places, grid));
  days.forEach((day, dayIndex) => { day.campaigns = makeCampaigns(random, scenario, dayIndex, day); });

  const festivalBandPersons = SIZE_BANDS.map(() => 0);
  const festivalBandGroups = SIZE_BANDS.map(() => 0);
  for (const group of groups) {
    const band = bandIndex(group.size);
    festivalBandPersons[band] += group.size;
    festivalBandGroups[band] += 1;
  }

  return {
    schema: SCHEMA,
    id: scenario.id,
    title: scenario.title,
    label: 'date demo',
    generator: 'backend/tools/generate-demo-data.js',
    seed: scenario.seed,
    venue: {
      id: venue.id,
      name: venue.name,
      center: venue.center,
      outline: venue.outline,
      zones: (venue.zones ?? []).map((z) => ({ id: z.id, name: z.name, capacity: z.capacity, polygon: z.polygon })),
    },
    grid: {
      cellMeters: grid.cellMeters,
      rows: grid.rows,
      columns: grid.columns,
      origin: grid.origin,
      cells: grid.cells,
    },
    places,
    days,
    festival: {
      uniqueAttendance: scenario.uniqueAttendance,
      dayCount: days.length,
      groups: SIZE_BANDS.map((band, i) => ({ label: band.label, persons: festivalBandPersons[i], groups: festivalBandGroups[i] })),
    },
  };
}

export function generateAll(venue) {
  const places = loadPlaces(venue);
  const grid = makeGrid(venue, places, DEMO_CELL_METERS);
  return SCENARIOS.map((scenario) => ({
    fileName: `demo-${scenario.id}.json`,
    dataset: generateScenario(venue, scenario, places, grid),
  }));
}

// ---------------------------------------------------------------------------------------
// The rules the numbers keep. Returns the list of broken rules (empty = coherent).

export function checkCoherence(dataset) {
  const problems = [];
  const fail = (message) => problems.push(message);
  const placeIds = new Set(dataset.places.map((p) => p.id));
  const entranceIds = new Set(dataset.places.filter((p) => p.kind === 'entrance').map((p) => p.id));
  const sum = (values) => values.reduce((a, b) => a + b, 0);
  const dayAttendanceSum = sum(dataset.days.map((d) => d.attendance));

  if (dataset.festival.uniqueAttendance > dayAttendanceSum) fail('unique people exceed the sum of the days');
  if (dataset.festival.uniqueAttendance < Math.max(...dataset.days.map((d) => d.attendance))) fail('unique people below the busiest day');
  if (sum(dataset.festival.groups.map((g) => g.persons)) !== dataset.festival.uniqueAttendance) fail('festival group persons do not sum to unique attendance');

  for (const day of dataset.days) {
    const where = `day ${day.id}`;
    const buckets = (day.closeMinute - day.openMinute) / day.bucketMinutes + 1;
    if (day.present.length !== buckets) fail(`${where}: present has ${day.present.length} buckets, expected ${buckets}`);
    if (Math.max(...day.present) > day.attendance) fail(`${where}: people present exceed attendance`);
    if (day.peakPresent !== Math.max(...day.present) || day.present[day.peakBucket] !== day.peakPresent) fail(`${where}: peak does not match the curve`);
    if (day.attendance > dataset.festival.uniqueAttendance) fail(`${where}: attendance exceeds unique people`);
    if (sum(day.groups.map((g) => g.persons)) !== day.attendance) fail(`${where}: group persons do not sum to attendance`);
    if (sum(day.groups.map((g) => g.groups)) !== day.groupCount) fail(`${where}: group count mismatch`);

    // Per bucket: places sum to the curve, cells sum to the curve.
    for (let k = 0; k < day.present.length; k++) {
      let inPlaces = 0;
      for (const row of day.occupancy) inPlaces += row[k];
      if (inPlaces !== day.present[k]) { fail(`${where}: occupancy of the places is not the curve at bucket ${k}`); break; }
    }
    for (let k = 0; k < day.present.length; k++) {
      if (sum(day.heat[k]) !== day.present[k]) { fail(`${where}: heat map is not the curve at bucket ${k}`); break; }
    }
    if (day.heat.some((row) => row.length !== dataset.grid.cells.length)) fail(`${where}: heat row length differs from the grid`);

    // Visits, flows, entrances.
    const visitSum = sum(day.placeStats.map((s) => s.visits));
    const flowSum = sum(day.flows.map((f) => f.count));
    const entranceVisits = sum(day.placeStats.filter((s) => entranceIds.has(s.placeId)).map((s) => s.visits));
    if (entranceVisits !== day.attendance) fail(`${where}: entrance visits are not the attendance`);
    if (flowSum !== visitSum - day.attendance) fail(`${where}: flows are not visits minus arrivals`);
    for (const flow of day.flows) {
      if (!placeIds.has(flow.from) || !placeIds.has(flow.to) || flow.from === flow.to) fail(`${where}: bad flow ${flow.from} > ${flow.to}`);
    }
    for (const place of dataset.places) {
      const stats = day.placeStats.find((s) => s.placeId === place.id);
      const inflow = sum(day.flows.filter((f) => f.to === place.id).map((f) => f.count));
      const outflow = sum(day.flows.filter((f) => f.from === place.id).map((f) => f.count));
      const arrivals = entranceIds.has(place.id) ? stats.visits : 0;
      if (inflow + arrivals !== stats.visits) fail(`${where}: visits of ${place.id} are not inflow plus arrivals`);
      if (outflow > stats.visits) fail(`${where}: outflow of ${place.id} exceeds its visits`);
    }
    // A place cannot hold more people at once than it has visits in the day.
    day.occupancy.forEach((row, p) => {
      const stats = day.placeStats[p];
      if (Math.max(...row) > stats.visits) fail(`${where}: occupancy of ${stats.placeId} exceeds its visits`);
    });

    // Campaigns: a funnel that never grows, sent to people who were inside.
    for (const c of day.campaigns) {
      const k = (c.sentMinute - day.openMinute) / day.bucketMinutes;
      if (c.audience !== day.present[k]) fail(`${where}: campaign ${c.id} audience is not the people present`);
      if (!(c.delivered <= c.audience && c.shown <= c.delivered && c.opened <= c.shown && c.conversions <= c.opened)) fail(`${where}: campaign ${c.id} funnel is not monotonic`);
      if (c.conversions < 0) fail(`${where}: campaign ${c.id} negative count`);
    }
  }
  return problems;
}

// ---------------------------------------------------------------------------------------

function parseArguments(argv) {
  const options = { out: DEFAULT_OUT, venue: DEFAULT_VENUE };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--out') options.out = resolve(argv[++i]);
    else if (argv[i] === '--venue') options.venue = resolve(argv[++i]);
    else throw new Error(`unknown argument ${argv[i]}`);
  }
  return options;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const options = parseArguments(process.argv.slice(2));
  const venue = JSON.parse(readFileSync(options.venue, 'utf8'));
  mkdirSync(options.out, { recursive: true });
  for (const { fileName, dataset } of generateAll(venue)) {
    const problems = checkCoherence(dataset);
    if (problems.length > 0) {
      console.error(`${fileName}: incoherent:\n  ${problems.join('\n  ')}`);
      process.exit(1);
    }
    writeFileSync(join(options.out, fileName), JSON.stringify(dataset) + '\n');
    console.log(`${fileName}: ${dataset.days.length} day(s), ${dataset.festival.uniqueAttendance} people`);
  }
}
