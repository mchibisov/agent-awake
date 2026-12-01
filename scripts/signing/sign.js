#!/usr/bin/env node
'use strict';
// Signs a token with a private key file. For tests and support.
// Usage: node scripts/signing/sign.js <private key file> '<payload JSON without a and v>'
const fs = require('node:fs');
const { loadPrivateKey, sign } = require('./token');

const [file, payload] = process.argv.slice(2);
if (!file || !payload) { console.error("usage: node scripts/signing/sign.js <key file> '{\"t\":\"update\",...}'"); process.exit(2); }
process.stdout.write(sign(loadPrivateKey(fs.readFileSync(file, 'utf8')), JSON.parse(payload)) + '\n');
