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
  // Per client address. Sized for a shared address (venue Wi-Fi, carrier
  // NAT): one phone makes about 0.43 requests per second (docs/DECISIONS.md
  // 54), so 130 per second serves about 300 phones behind one address, and a
  // burst of 400 (about 3 seconds) lets all of them fetch at once when the
  // network comes back. See README, "Rate limiting".
  ratePerSec: 130,
  rateBurst: 400,
  // Per client address and group tag, for POST of a packet that is new to the
  // group. See README, "Rate limiting", row "tag flush".
  tagRatePerSec: 10,
  tagRateBurst: 40,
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
    tagRatePerSec: numberFrom(env.FF_TAG_RATE_PER_SEC, DEFAULTS.tagRatePerSec, 0, 1_000_000),
    tagRateBurst: numberFrom(env.FF_TAG_RATE_BURST, DEFAULTS.tagRateBurst, 1, 1_000_000),
    headersTimeoutMs: DEFAULTS.headersTimeoutMs,
    bodyTimeoutMs: DEFAULTS.bodyTimeoutMs,
    organizerPubkey: hex64From(env.FF_ORGANIZER_PUBKEY),
    organizerToken: hex64From(env.FF_ORGANIZER_TOKEN),
    dataFile: env.FF_DATA_FILE && env.FF_DATA_FILE.trim() ? env.FF_DATA_FILE.trim() : '',
  };
}
