import { mkdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));

/** The e2e project root (this package). */
export const E2E_ROOT = resolve(here, '..');
/** The akibaru repository root. */
export const REPO_ROOT = resolve(E2E_ROOT, '..');

/** The real guard hook script. Override with AKIBARU_GATE (e.g. e2e/fixtures/stub-gate.sh while the host is in progress). */
export const GATE_SCRIPT = resolve(process.env.AKIBARU_GATE ?? join(REPO_ROOT, 'MacHost', 'Scripts', 'akibaru-gate'));
/** The host binary built by `swift build` (scripts/build-host.sh). Override with AKIBARU_HOST_BIN. */
export const HOST_BINARY = resolve(process.env.AKIBARU_HOST_BIN ?? join(REPO_ROOT, 'MacHost', '.build', 'debug', 'AkibaruHost'));

/** Scratch space for host logs, outbox logs and pairing files (inside the gitignored .e2e/ output dir). */
export function runtimeDir(...parts: string[]): string {
  const dir = join(E2E_ROOT, '.e2e', 'runtime', ...parts);
  mkdirSync(dir, { recursive: true });
  return dir;
}
