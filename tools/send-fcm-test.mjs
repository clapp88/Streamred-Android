#!/usr/bin/env node
// Experimental sender for one Firebase Cloud Messaging test.
// The service-account JSON is a secret. Pass its path; do not commit it.
//
//   node tools/send-fcm-test.mjs --key /path/to/service-account.json --token <device-token>
//   node tools/send-fcm-test.mjs --key /path/to/service-account.json --topic test
//
// A phone only receives the message after the app has registered that token,
// or subscribed to that topic. Without either, Firebase still accepts the key
// and reports that the token is unknown.

import { createSign } from 'node:crypto';
import { readFile } from 'node:fs/promises';

function arg(name) {
  const i = process.argv.indexOf(name);
  return i >= 0 ? process.argv[i + 1] : undefined;
}

function b64url(value) {
  return Buffer.from(value).toString('base64url');
}

const keyPath = arg('--key');
const token = arg('--token');
const topic = arg('--topic');
const title = arg('--title') ?? '88 Streams test';
const body = arg('--body') ?? 'Push notifications are reaching this device.';

if (!keyPath || (!token && !topic) || (token && topic)) {
  console.error('Usage: node tools/send-fcm-test.mjs --key <service-account.json> (--token <device-token> | --topic <name>) [--title ...] [--body ...]');
  process.exit(1);
}

const account = JSON.parse(await readFile(keyPath, 'utf8'));
if (account.type !== 'service_account' || !account.private_key || !account.client_email || !account.project_id) {
  console.error('That file is not a Firebase service-account key.');
  process.exit(1);
}

const now = Math.floor(Date.now() / 1000);
const header = b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
const claim = b64url(JSON.stringify({
  iss: account.client_email,
  scope: 'https://www.googleapis.com/auth/firebase.messaging',
  aud: account.token_uri,
  iat: now,
  exp: now + 3600,
}));
const signer = createSign('RSA-SHA256');
signer.update(`${header}.${claim}`);
const assertion = `${header}.${claim}.${signer.sign(account.private_key).toString('base64url')}`;

const tokenResponse = await fetch(account.token_uri, {
  method: 'POST',
  headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
  body: new URLSearchParams({
    grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
    assertion,
  }),
});
const tokenBody = await tokenResponse.json();
if (!tokenResponse.ok) {
  console.error('Google rejected the key:', tokenBody.error ?? tokenResponse.status);
  process.exit(1);
}

const message = {
  notification: { title, body },
  data: { source: 'send-fcm-test' },
};
if (token) message.token = token;
if (topic) message.topic = topic;

const sendResponse = await fetch(`https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`, {
  method: 'POST',
  headers: {
    Authorization: `Bearer ${tokenBody.access_token}`,
    'Content-Type': 'application/json',
  },
  body: JSON.stringify({ message }),
});
const sendBody = await sendResponse.json();
if (!sendResponse.ok) {
  const error = sendBody.error ?? {};
  console.error(`FCM refused the message (${sendResponse.status} ${error.status ?? ''}): ${error.message ?? 'unknown error'}`);
  process.exit(1);
}

console.log(`Sent from project ${account.project_id} as ${account.client_email}`);
console.log(sendBody.name);
