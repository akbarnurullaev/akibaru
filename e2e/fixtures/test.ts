// The suite's `test`: the mobile engine's test plus Akibaru fixtures.
//
//   host          (worker) real AkibaruHost on 19847/19848 with test guard settings
//   pairedPhone   (worker, auto) fresh app install on the simulator, paired via deep link
//   world         (test) fresh Acme Shop repo + fake HF/paste.evil server + unique session name
//   fakeAgent     (test) replays a scenario through the real gate script, in the background
//   isolatedHost  (test) a second host on 29847/29848 that writes its pairing URL to a file (N4)
//   tmuxSessions  (test) tmux session names to kill after the test

import { test as base } from '@e2e-dev/mobile';
import type { App, Screen } from 'e2e';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { runScenario } from '../../demo/agent/fake-agent.mjs';
import { APPROVAL_TIMEOUT_MS, startHost, type Host } from './host.ts';
import { pairPhone } from './pair.ts';
import { GATE_SCRIPT, runtimeDir } from './paths.ts';
import { pendingApprovalIds, readOutbox } from './protocol.ts';
import { tmuxKillSession } from './tmux.ts';
import { guardTab } from './ui.ts';
import { createWorld, type World } from './world.ts';

export const TEST_PORTS = { wsPort: 19847, hookPort: 19848 } as const;
export const ISOLATED_PORTS = { wsPort: 29847, hookPort: 29848 } as const;

export interface AgentStep {
  readonly i: number;
  readonly tool: string;
  readonly decision: string;
  readonly reason: string;
  readonly exitCode: number | null;
  readonly executed: boolean;
  readonly ms: number;
}

export interface FakeAgent {
  /**
   * Starts a scenario (demo/agent/scenarios/<name>.json) in the background, as the world's session
   * unless another is given. Resolves with the agent's step log when the scenario ends.
   */
  run(scenario: string, options?: { session?: string; vault?: boolean }): Promise<AgentStep[]>;
}

export interface TmuxSessions {
  /** Registers a tmux session name for cleanup and returns it. */
  track(name: string): string;
}

async function waitUntil(check: () => boolean, timeoutMs: number): Promise<boolean> {
  const deadline = Date.now() + timeoutMs;
  while (!check()) {
    if (Date.now() > deadline) return false;
    await new Promise((r) => setTimeout(r, 250));
  }
  return true;
}

export const test = base.extend<
  { world: World; fakeAgent: FakeAgent; isolatedHost: Host; tmuxSessions: TmuxSessions },
  { host: Host; pairedPhone: void }
>({
  host: [
    async ({}, use) => {
      const host = await startHost(TEST_PORTS);
      try {
        await use(host);
      } finally {
        await host.stop();
      }
    },
    { scope: 'worker' },
  ],

  pairedPhone: [
    async ({ device, app, screen, host }, use) => {
      await pairPhone(device, app, screen, host);
      await use();
    },
    { scope: 'worker', auto: true },
  ],

  world: async ({}, use) => {
    const { world, close } = await createWorld();
    try {
      await use(world);
    } finally {
      await close();
    }
  },

  fakeAgent: async ({ world, host }, use) => {
    if (!existsSync(GATE_SCRIPT)) {
      throw new Error(`gate script not found at ${GATE_SCRIPT} (set AKIBARU_GATE to override)`);
    }
    const controller = new AbortController();
    const runs: Promise<unknown>[] = [];
    try {
      await use({
        run(scenario, options = {}) {
          const promise = runScenario({
            scenario,
            cwd: world.repo,
            session: options.session ?? world.session,
            hookPort: host.hookPort,
            port: world.hfPort,
            logFile: world.agentLog,
            gatePath: GATE_SCRIPT,
            vault: options.vault ?? false,
            signal: controller.signal,
          }) as Promise<AgentStep[]>;
          runs.push(promise.catch(() => undefined));
          return promise;
        },
      });
    } finally {
      // Stop the agent (kills an in-flight gate call), then let the host resolve whatever it still has
      // pending for this session, so no stale approval card leaks into the next test.
      controller.abort();
      await Promise.all(runs);
      await waitUntil(
        () => pendingApprovalIds(readOutbox(host.outboxLog), world.session).length === 0,
        APPROVAL_TIMEOUT_MS + 5000,
      );
    }
  },

  isolatedHost: async ({}, use) => {
    const pairingFile = join(runtimeDir(`pairing-${Date.now()}`), 'pairing-url.txt');
    const host = await startHost({ ...ISOLATED_PORTS, pairingFile });
    try {
      await use(host);
    } finally {
      await host.stop();
    }
  },

  tmuxSessions: async ({}, use) => {
    const names = new Set<string>();
    try {
      await use({
        track(name) {
          names.add(name);
          return name;
        },
      });
    } finally {
      for (const name of names) tmuxKillSession(name);
    }
  },
});

/** Relaunches the app and opens the Guard tab (every UI test starts here). */
export async function openGuard(app: App, screen: Screen): Promise<void> {
  await app.open();
  await guardTab(screen).tap();
}
