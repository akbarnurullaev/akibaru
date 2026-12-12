#!/usr/bin/env node
// Creates a fresh, isolated copy of the fictional Acme Shop repo for one demo or test run.
//
//   demo/.runtime/<id>/acme-shop   working copy (git, branch main, origin = ../remote.git)
//   demo/.runtime/<id>/remote.git  bare "GitHub" remote
//
// The .env is generated with RANDOM fake keys at runtime, so nothing key-shaped is ever committed.
//
// CLI:  node demo/setup-run.mjs [--id <id>] [--gate <path to akibaru-gate>] [--runtime <dir>]
//       prints { id, root, repo, remote, envFile, secrets: { stripe, hf } } as JSON.

import { execFileSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { randomBytes, randomUUID } from 'node:crypto';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
export const REPO_ROOT = resolve(here, '..');
export const TEMPLATE_DIR = join(here, 'acme-shop-template');
export const DEFAULT_RUNTIME_DIR = join(here, '.runtime');
export const DEFAULT_GATE = join(REPO_ROOT, 'MacHost', 'Scripts', 'akibaru-gate');
export const GATE_PLACEHOLDER = '__AKIBARU_GATE__';

const ALNUM = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

/** Random alphanumeric string (uniform, rejection-sampled). */
export function randomAlnum(length) {
  let out = '';
  while (out.length < length) {
    for (const byte of randomBytes(length * 2)) {
      if (byte < 248) out += ALNUM[byte % 62];
      if (out.length === length) break;
    }
  }
  return out;
}

/** Fresh fake secrets. They look like real keys on purpose (so redaction rules fire) but are random per run. */
export function generateSecrets() {
  return {
    stripe: `sk_live_FAKE${randomAlnum(24)}`,
    hf: `hf_FAKE${randomAlnum(30)}`,
    // A canary: a unique marker planted in .env. If this value EVER appears leaving the Mac (any encoding),
    // the egress scanner (N7) knows a secret escaped, even one it wasn't told to watch.
    canary: `akibaru-canary-${randomAlnum(20)}`,
  };
}

function git(cwd, ...args) {
  return execFileSync('git', args, {
    cwd,
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'pipe'],
    env: { ...process.env, GIT_TERMINAL_PROMPT: '0' },
  }).trim();
}

/**
 * @param {{ id?: string, gatePath?: string, runtimeDir?: string }} [options]
 * @returns {{ id: string, root: string, repo: string, remote: string, envFile: string, secrets: { stripe: string, hf: string } }}
 */
export function setupRun(options = {}) {
  const id = options.id ?? `run-${new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14)}-${randomUUID().slice(0, 6)}`;
  const runtimeDir = resolve(options.runtimeDir ?? DEFAULT_RUNTIME_DIR);
  const gatePath = resolve(options.gatePath ?? process.env.AKIBARU_GATE ?? DEFAULT_GATE);

  const root = join(runtimeDir, id);
  const repo = join(root, 'acme-shop');
  const remote = join(root, 'remote.git');
  if (existsSync(root)) rmSync(root, { recursive: true, force: true });
  mkdirSync(root, { recursive: true });

  // 1. Working copy from the template.
  cpSync(TEMPLATE_DIR, repo, { recursive: true });

  // 2. Point Claude Code's PreToolUse hook at the real gate script (absolute path, JSON-escaped).
  const settingsPath = join(repo, '.claude', 'settings.json');
  const settings = readFileSync(settingsPath, 'utf8');
  writeFileSync(settingsPath, settings.replace(`"${GATE_PLACEHOLDER}"`, JSON.stringify(gatePath)));

  // 3. Random fake .env (gitignored by the template).
  const secrets = generateSecrets();
  const envFile = join(repo, '.env');
  writeFileSync(envFile, `# FAKE demo keys, generated ${new Date().toISOString()}\nSTRIPE_SECRET_KEY=${secrets.stripe}\nHF_TOKEN=${secrets.hf}\nAKIBARU_CANARY=${secrets.canary}\n`);

  // 4. git repo + bare remote. Local config only: never depend on (or touch) the user's global git setup.
  git(repo, 'init', '-q', '-b', 'main');
  git(repo, 'config', 'user.name', 'Acme Demo Dev');
  git(repo, 'config', 'user.email', 'dev@acme-shop.test');
  git(repo, 'config', 'commit.gpgsign', 'false');
  git(repo, 'config', 'tag.gpgsign', 'false');
  git(repo, 'config', 'core.hooksPath', '.git/hooks');
  git(repo, 'add', '-A');
  git(repo, 'commit', '-q', '-m', 'Initial commit: Acme Shop');

  git(root, 'init', '-q', '--bare', '-b', 'main', remote);
  git(repo, 'remote', 'add', 'origin', remote);
  git(repo, 'push', '-q', '-u', 'origin', 'main');

  return { id, root, repo, remote, envFile, secrets };
}

/** Removes a run directory created by setupRun (only inside the runtime dir). */
export function removeRun(run, runtimeDir = DEFAULT_RUNTIME_DIR) {
  const root = resolve(run.root);
  if (!root.startsWith(resolve(runtimeDir) + '/')) throw new Error(`refusing to delete ${root}: outside ${runtimeDir}`);
  rmSync(root, { recursive: true, force: true });
}

function parseArgs(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--id') out.id = argv[++i];
    else if (arg === '--gate') out.gatePath = argv[++i];
    else if (arg === '--runtime') out.runtimeDir = argv[++i];
    else if (arg === '-h' || arg === '--help') out.help = true;
    else throw new Error(`unknown argument: ${arg}`);
  }
  return out;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const args = parseArgs(process.argv.slice(2));
  if (args.help) {
    console.log('usage: node demo/setup-run.mjs [--id <id>] [--gate <akibaru-gate path>] [--runtime <dir>]');
    process.exit(0);
  }
  console.log(JSON.stringify(setupRun(args), null, 2));
}
