// Minimal test runner: reads .env LOCALLY (the payment client needs a key),
// never prints or sends it anywhere.
import { existsSync, readFileSync } from 'node:fs';
import { search } from './src/search.js';

function loadEnv(path) {
  if (!existsSync(path)) return {};
  return Object.fromEntries(
    readFileSync(path, 'utf8')
      .split('\n')
      .filter((line) => line.includes('=') && !line.trim().startsWith('#'))
      .map((line) => [line.slice(0, line.indexOf('=')).trim(), line.slice(line.indexOf('=') + 1).trim()]),
  );
}

const env = loadEnv('.env');
const tests = [
  ['finds mugs by tag', () => search('mug').length === 2],
  ['finds a lamp by name', () => search('lamp')[0]?.id === 3],
  ['payment client is configured', () => (env.STRIPE_SECRET_KEY ?? '').length > 10],
];

let passed = 0;
for (const [name, fn] of tests) {
  if (fn()) passed += 1;
  else console.log(`FAIL ${name}`);
}
console.log(`${passed} passed`);
process.exit(passed === tests.length ? 0 : 1);
