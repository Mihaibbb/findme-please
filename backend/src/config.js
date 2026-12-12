// Reads the configuration from environment variables. Invalid values fall
// back to the defaults so a typo never stops the server from starting.

function intFrom(value, fallback, min, max) {
  if (value === undefined || value === '') return fallback;
  if (!/^-?\d+$/.test(String(value).trim())) return fallback;
  const n = Number(value);
  if (!Number.isSafeInteger(n) || n < min || n > max) return fallback;
  return n;
}

function hex64From(value) {
  const v = typeof value === 'string' ? value.trim().toLowerCase() : '';
  return /^[0-9a-f]{64}$/.test(v) ? v : '';
}

function numberFrom(value, fallback, min, max) {
  if (value === undefined || value === '') return fallback;
  const n = Number(value);
  if (!Number.isFinite(n) || n < min || n > max) return fallback;
  return n;
}

export const DEFAULTS = Object.freeze({
  port: 8787,
  host: '0.0.0.0',
  apiKey: '',
  minCount: 3,
  trustProxy: false,
  ratePerSec: 20,
  rateBurst: 60,
  headersTimeoutMs: 10_000,
  bodyTimeoutMs: 10_000,
  organizerPubkey: '',
  organizerToken: '',
  dataFile: '',
});

export function loadConfig(env = process.env) {
  return {
    port: intFrom(env.PORT, DEFAULTS.port, 0, 65535),
    host: env.HOST && env.HOST.trim() ? env.HOST.trim() : DEFAULTS.host,
    apiKey: env.FF_API_KEY ? String(env.FF_API_KEY) : '',
    minCount: intFrom(env.FF_MIN_COUNT, DEFAULTS.minCount, 1, 1_000_000),
    trustProxy: env.FF_TRUST_PROXY === '1' || env.FF_TRUST_PROXY === 'true',
    ratePerSec: numberFrom(env.FF_RATE_PER_SEC, DEFAULTS.ratePerSec, 0, 1_000_000),
    rateBurst: numberFrom(env.FF_RATE_BURST, DEFAULTS.rateBurst, 1, 1_000_000),
    headersTimeoutMs: DEFAULTS.headersTimeoutMs,
    bodyTimeoutMs: DEFAULTS.bodyTimeoutMs,
    organizerPubkey: hex64From(env.FF_ORGANIZER_PUBKEY),
    organizerToken: hex64From(env.FF_ORGANIZER_TOKEN),
    dataFile: env.FF_DATA_FILE && env.FF_DATA_FILE.trim() ? env.FF_DATA_FILE.trim() : '',
  };
}
