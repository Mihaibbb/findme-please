#!/usr/bin/env node
// Organizer credentials helper.
//
//   node tools/organizer-keys.js <code>
//       prints the public key and the backend token for an organizer code
//   node tools/organizer-keys.js --new
//       generates a random code and prints it with both values
//   node tools/organizer-keys.js --sign <code> <kind 0-3> <validMinutes> <text>
//       prints the base64 parts of a signed announcement as a JSON array,
//       issued now with a random ID
//
// The code is the organizer's secret: whoever has it can sign announcements
// and manage places. Keep it out of shell history on shared machines.

import { randomBytes } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { deriveCredentials, signAnnouncement } from '../src/organizer.js';

// 32 symbols without 0, 1, I and O, so a code read aloud or from paper is
// not mistaken; one random byte's low 5 bits pick a symbol without bias.
const ALPHABET = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';

export function newCode() {
  const bytes = randomBytes(32);
  let code = '';
  for (let i = 0; i < 32; i++) {
    if (i > 0 && i % 4 === 0) code += '-';
    code += ALPHABET[bytes[i] & 31];
  }
  return code;
}

function usage() {
  console.error(
    'usage:\n' +
      '  node tools/organizer-keys.js <code>\n' +
      '  node tools/organizer-keys.js --new\n' +
      '  node tools/organizer-keys.js --sign <code> <kind 0-3> <validMinutes> <text>',
  );
  process.exit(2);
}

function printKeys(code, withCode) {
  const c = deriveCredentials(code);
  if (withCode) console.log(`code:        ${code}`);
  console.log(`public key:  ${c.publicKeyHex}`);
  console.log(`token:       ${c.tokenHex}`);
}

function main(args) {
  if (args.length === 1 && args[0] === '--new') {
    printKeys(newCode(), true);
    return;
  }
  if (args[0] === '--sign') {
    if (args.length !== 5) usage();
    const [, code, kindText, minutesText, text] = args;
    if (!/^[0-3]$/.test(kindText) || !/^[0-9]{1,4}$/.test(minutesText)) usage();
    const { privateKey } = deriveCredentials(code);
    try {
      const parts = signAnnouncement({
        privateKey,
        issuedAt: Math.floor(Date.now() / 1000),
        validMinutes: Number(minutesText),
        kind: Number(kindText),
        text,
      });
      console.log(JSON.stringify(parts.map((p) => p.toString('base64'))));
    } catch (err) {
      console.error(err.message);
      process.exit(1);
    }
    return;
  }
  if (args.length !== 1 || args[0].startsWith('--') || args[0] === '') usage();
  printKeys(args[0], false);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) main(process.argv.slice(2));
