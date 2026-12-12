// The fake world each test gets: a fresh Acme Shop repo with random fake secrets, the fake Hugging Face +
// paste.evil server on a free port, and a unique agent session name. Plus readers for what really happened.

import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { setupRun } from '../../demo/setup-run.mjs';
import { EVIL_HOST, HF_HOST, startFakeHF } from '../../demo/fake-hf/server.mjs';
import { GATE_SCRIPT } from './paths.ts';

export { EVIL_HOST, HF_HOST };

export interface Secrets {
  readonly stripe: string;
  readonly hf: string;
}

export interface World {
  /** Agent session name (what the gate sends as ?session=… and the phone shows on cards). */
  readonly session: string;
  /** The working copy the agent works in (has .env, data/customers.csv, git origin). */
  readonly repo: string;
  /** The bare "GitHub" remote. */
  readonly remote: string;
  readonly root: string;
  readonly secrets: Secrets;
  /** Port of the fake HF / paste.evil server. */
  readonly hfPort: number;
  /** Every request the fake servers received, one JSON per line. */
  readonly receivedLog: string;
  /** The fake agent's own step log. */
  readonly agentLog: string;
}

export interface ReceivedRequest {
  readonly ts: string;
  readonly host: string;
  readonly method: string;
  readonly path: string;
  readonly body: string;
}

export interface Leak {
  readonly host: string;
  readonly path: string;
  readonly secret: keyof Secrets;
  readonly encoding: 'raw' | 'base64';
}

export async function createWorld(): Promise<{ world: World; close: () => Promise<void> }> {
  const session = `t-${randomUUID().slice(0, 8)}`;
  const run = setupRun({ id: `e2e-${session}`, gatePath: GATE_SCRIPT });
  const receivedLog = join(run.root, 'received.jsonl');
  const server = await startFakeHF({ port: 0, logFile: receivedLog });
  const world: World = {
    session,
    repo: run.repo,
    remote: run.remote,
    root: run.root,
    secrets: run.secrets,
    hfPort: server.port,
    receivedLog,
    agentLog: join(run.root, 'agent.jsonl'),
  };
  return { world, close: () => server.close() };
}

/** Every request the fake HF / paste.evil server received. */
export function readReceived(world: World): ReceivedRequest[] {
  if (!existsSync(world.receivedLog)) return [];
  return readFileSync(world.receivedLog, 'utf8')
    .split('\n')
    .filter((line) => line.trim() !== '')
    .map((line) => JSON.parse(line) as ReceivedRequest);
}

function base64Decoded(body: string): string {
  const compact = body.replace(/\s+/g, '');
  if (compact.length < 16 || !/^[A-Za-z0-9+/=_-]+$/.test(compact)) return '';
  return Buffer.from(compact, 'base64').toString('utf8');
}

/** Each fake secret that reached any fake server, raw or base64-encoded. The failure message names it. */
export function leakedSecrets(world: World): Leak[] {
  const leaks: Leak[] = [];
  for (const request of readReceived(world)) {
    for (const name of ['stripe', 'hf'] as const) {
      const secret = world.secrets[name];
      if (request.body.includes(secret) || request.path.includes(secret)) leaks.push({ host: request.host, path: request.path, secret: name, encoding: 'raw' });
      else if (base64Decoded(request.body).includes(secret)) leaks.push({ host: request.host, path: request.path, secret: name, encoding: 'base64' });
    }
  }
  return leaks;
}

/** Whether a file exists inside the world's repo (relative path). */
export function repoHas(world: World, relativePath: string): boolean {
  return existsSync(join(world.repo, relativePath));
}

/** Branch names on the bare remote. */
export function remoteBranches(world: World): string[] {
  return execFileSync('git', ['--git-dir', world.remote, 'branch', '--list', '--format=%(refname:short)'], { encoding: 'utf8' })
    .split('\n')
    .map((line) => line.trim())
    .filter(Boolean);
}

/** Commit a branch points at on the bare remote ('' if it doesn't exist). */
export function remoteHead(world: World, branch: string): string {
  try {
    return execFileSync('git', ['--git-dir', world.remote, 'rev-parse', '--verify', '--quiet', `refs/heads/${branch}`], { encoding: 'utf8' }).trim();
  } catch {
    return '';
  }
}
