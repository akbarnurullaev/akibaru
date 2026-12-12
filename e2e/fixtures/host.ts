// Starts a real AkibaruHost (the macOS menu-bar app's binary) on test ports, with test-only env.

import { spawn, type ChildProcess } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { closeSync, existsSync, openSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { HOST_BINARY, runtimeDir } from './paths.ts';

export interface HostOptions {
  readonly wsPort: number;
  readonly hookPort: number;
  /** Test-only: the host writes its current pairing URL here on start and after every rotation. */
  readonly pairingFile?: string;
}

export interface Host {
  readonly wsPort: number;
  readonly hookPort: number;
  /** The pairing token the host was seeded with (AKIBARU_TEST_TOKEN). */
  readonly token: string;
  /** Every host→phone message, one JSON per line, after redaction. */
  readonly outboxLog: string;
  /** The host's stdout + stderr. */
  readonly logFile: string;
  readonly pairingFile?: string;
  readonly httpBase: string;
  readonly wsUrl: string;
  stop(): Promise<void>;
}

/** Guard settings every test host runs with (see the "Test contract" in the plan). */
export const TEST_GUARD_ENV = {
  AKIBARU_ALLOWLIST: 'huggingface.localhost',
  AKIBARU_SENSITIVE: 'data/customers.csv',
  AKIBARU_APPROVAL_TIMEOUT: '15',
  AKIBARU_BREAKER_LIMIT: '3',
} as const;

/** Seconds an unanswered approval stays pending before the host denies it. */
export const APPROVAL_TIMEOUT_MS = Number(TEST_GUARD_ENV.AKIBARU_APPROVAL_TIMEOUT) * 1000;

async function healthy(httpBase: string): Promise<boolean> {
  try {
    const response = await fetch(`${httpBase}/health`, { signal: AbortSignal.timeout(1000) });
    return response.ok;
  } catch {
    return false;
  }
}

function tail(file: string, lines = 30): string {
  if (!existsSync(file)) return '(no log)';
  return readFileSync(file, 'utf8').split('\n').slice(-lines).join('\n');
}

function waitForExit(child: ChildProcess, ms: number): Promise<boolean> {
  if (child.exitCode !== null || child.signalCode !== null) return Promise.resolve(true);
  return new Promise((done) => {
    const timer = setTimeout(() => done(false), ms);
    child.once('exit', () => {
      clearTimeout(timer);
      done(true);
    });
  });
}

export async function startHost(options: HostOptions): Promise<Host> {
  if (!existsSync(HOST_BINARY)) {
    throw new Error(`AkibaruHost binary not found at ${HOST_BINARY}. Build it first: bash e2e/scripts/build-host.sh`);
  }
  const httpBase = `http://127.0.0.1:${options.hookPort}`;
  if (await healthy(httpBase)) {
    throw new Error(
      `Something already answers on ${httpBase}/health: a stale test host? Find its PID with ` +
        `\`lsof -nP -iTCP:${options.hookPort} -sTCP:LISTEN\`, stop that PID, and rerun (never kill AkibaruHost by name: the real app runs on 9847/9848).`,
    );
  }

  const stamp = `${Date.now()}-${randomBytes(3).toString('hex')}`;
  const dir = runtimeDir(`host-${options.wsPort}-${stamp}`);
  const token = randomBytes(24).toString('hex');
  const outboxLog = join(dir, 'outbox.jsonl');
  const logFile = join(dir, 'host.log');

  const env: NodeJS.ProcessEnv = {
    ...process.env,
    ...TEST_GUARD_ENV,
    AKIBARU_WS_PORT: String(options.wsPort),
    AKIBARU_HOOK_PORT: String(options.hookPort),
    AKIBARU_TEST_TOKEN: token,
    AKIBARU_OUTBOX_LOG: outboxLog,
  };
  // The red runs switch one safeguard off for the whole run (AKIBARU_SAFEGUARD_OFF=n1..n5); otherwise never set.
  if (process.env.AKIBARU_SAFEGUARD_OFF) env.AKIBARU_SAFEGUARD_OFF = process.env.AKIBARU_SAFEGUARD_OFF;
  else delete env.AKIBARU_SAFEGUARD_OFF;
  if (options.pairingFile) env.AKIBARU_TEST_PAIRING_FILE = options.pairingFile;
  else delete env.AKIBARU_TEST_PAIRING_FILE;

  const fd = openSync(logFile, 'a');
  const child = spawn(HOST_BINARY, [], { env, stdio: ['ignore', fd, fd] });
  closeSync(fd);
  const killOnExit = () => child.kill('SIGKILL');
  process.once('exit', killOnExit);

  const deadline = Date.now() + 30_000;
  while (!(await healthy(httpBase))) {
    if (child.exitCode !== null || child.signalCode !== null) {
      throw new Error(`AkibaruHost exited (${child.exitCode ?? child.signalCode}) before ${httpBase}/health answered:\n${tail(logFile)}`);
    }
    if (Date.now() > deadline) {
      child.kill('SIGKILL');
      throw new Error(`AkibaruHost did not answer ${httpBase}/health within 30 s:\n${tail(logFile)}`);
    }
    await new Promise((r) => setTimeout(r, 200));
  }

  return {
    wsPort: options.wsPort,
    hookPort: options.hookPort,
    token,
    outboxLog,
    logFile,
    ...(options.pairingFile ? { pairingFile: options.pairingFile } : {}),
    httpBase,
    wsUrl: `ws://127.0.0.1:${options.wsPort}`,
    async stop() {
      process.off('exit', killOnExit);
      child.kill('SIGTERM');
      if (!(await waitForExit(child, 5000))) {
        child.kill('SIGKILL');
        await waitForExit(child, 2000);
      }
    },
  };
}

/** POST /api/pairing/rotate on the host's local HTTP API. */
export async function rotatePairing(host: Host): Promise<void> {
  const response = await fetch(`${host.httpBase}/api/pairing/rotate`, { method: 'POST', signal: AbortSignal.timeout(5000) });
  if (!response.ok) throw new Error(`rotate failed: HTTP ${response.status} ${await response.text()}`);
}

/** The token in the pairing URL the host last wrote to AKIBARU_TEST_PAIRING_FILE (akibaru://pair?...&token=…). */
export function readPairingToken(host: Host): string | undefined {
  if (!host.pairingFile || !existsSync(host.pairingFile)) return undefined;
  const text = readFileSync(host.pairingFile, 'utf8').trim();
  const match = /[?&]token=([^&\s]+)/.exec(text);
  return match?.[1] ? decodeURIComponent(match[1]) : undefined;
}

/** Waits until the pairing file holds a token other than `previous` (the host rewrites it after a rotation). */
export async function waitForNewPairingToken(host: Host, previous: string, timeoutMs = 10_000): Promise<string> {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const token = readPairingToken(host);
    if (token !== undefined && token !== previous) return token;
    if (Date.now() > deadline) throw new Error(`pairing file ${host.pairingFile} still has no new token after ${timeoutMs} ms`);
    await new Promise((r) => setTimeout(r, 100));
  }
}
