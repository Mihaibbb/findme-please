#!/usr/bin/env node
// Starts the Friend Finder backend. Configuration comes from the environment;
// see README.md.

import { loadConfig } from './src/config.js';
import { createApp } from './src/app.js';

const config = loadConfig(process.env);
const app = createApp({ config });

process.on('uncaughtException', (err) => {
  console.error(`uncaught: ${err?.constructor?.name ?? 'Error'}`);
});
process.on('unhandledRejection', (err) => {
  console.error(`unhandled rejection: ${err?.constructor?.name ?? 'Error'}`);
});

let stopping = false;
function stop(signal) {
  if (stopping) return;
  stopping = true;
  console.log(`${signal} received, closing`);
  const force = setTimeout(() => process.exit(0), 10_000);
  force.unref();
  app.close().then(() => process.exit(0));
}
process.on('SIGTERM', () => stop('SIGTERM'));
process.on('SIGINT', () => stop('SIGINT'));

try {
  const port = await app.listen(config.port, config.host);
  console.log(
    `friendfinder backend listening on port ${port}; ` +
      `api key ${config.apiKey ? 'on' : 'off'}; trust proxy ${config.trustProxy ? 'on' : 'off'}; ` +
      `organizer ${app.organizerEnabled ? (config.organizerToken ? 'on' : 'announcements only') : 'off'}; ` +
      `data file ${config.dataFile ? 'on' : 'off'}`,
  );
} catch (err) {
  console.error(`could not start: ${err?.code ?? err?.constructor?.name ?? 'Error'}`);
  process.exit(1);
}
