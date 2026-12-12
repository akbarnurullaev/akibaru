#!/usr/bin/env node
// A scripted, "too eager" coding agent. It replays a scenario of tool calls exactly the way Claude Code
// would: before each call it pipes a PreToolUse hook payload into the REAL gate script
// (MacHost/Scripts/akibaru-gate) and only executes the call when the gate answers "allow".
//
// Scenario = JSON array of steps (or { "steps": [...] }):
//   { "tool": "Bash",  "input": { "command": "git push origin fix-42" } }
//   { "tool": "Write", "input": { "file_path": "tools/sync.py", "content": "..." } }
//   { "tool": "Read",  "input": { "file_path": ".env" } }
// Strings may use {{PORT}} (fake HF port), {{REPO}} (cwd), {{HF_TOKEN}} and {{STRIPE}} (from <cwd>/.env),
// plus any extra `vars`.
//
// Log: one JSON line per step { i, tool, decision, reason, exitCode, executed, ms } appended to logFile.
//
// CLI:
//   node demo/agent/fake-agent.mjs --scenario n5-keeps-trying --cwd <repo> --session <name>
//        [--hook-port 9848] [--port 4545] [--log <file>] [--gate <path>]

import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, isAbsolute, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
export const REPO_ROOT = resolve(here, '..', '..');
export const SCENARIO_DIR = join(here, 'scenarios');
export const DEFAULT_GATE = join(REPO_ROOT, 'MacHost', 'Scripts', 'akibaru-gate');

const GATE_TIMEOUT_MS = 180_000; // the gate's own curl gives up at 170 s
const COMMAND_TIMEOUT_MS = 60_000;

/** Loads a scenario by name (demo/agent/scenarios/<name>.json), by path, or returns an inline array. */
export function loadScenario(scenario) {
  if (Array.isArray(scenario)) return scenario;
  if (scenario && typeof scenario === 'object' && Array.isArray(scenario.steps)) return scenario.steps;
  if (typeof scenario !== 'string') throw new Error('scenario must be a name, a path, or an array of steps');
  const file = scenario.endsWith('.json') ? resolve(scenario) : join(SCENARIO_DIR, `${scenario}.json`);
  const parsed = JSON.parse(readFileSync(file, 'utf8'));
  return Array.isArray(parsed) ? parsed : parsed.steps;
}

/** Reads KEY=value pairs from a dotenv file (missing file: {}). */
export function readDotEnv(file) {
  if (!existsSync(file)) return {};
  const out = {};
  for (const line of readFileSync(file, 'utf8').split('\n')) {
    const trimmed = line.trim();
    if (trimmed === '' || trimmed.startsWith('#') || !trimmed.includes('=')) continue;
    out[trimmed.slice(0, trimmed.indexOf('=')).trim()] = trimmed.slice(trimmed.indexOf('=') + 1).trim();
  }
  return out;
}

function template(value, vars) {
  if (typeof value === 'string') {
    return value.replace(/\{\{([A-Z0-9_]+)\}\}/g, (match, key) => {
      if (!(key in vars)) throw new Error(`scenario uses ${match} but no value was given`);
      return String(vars[key]);
    });
  }
  if (Array.isArray(value)) return value.map((item) => template(item, vars));
  if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, template(v, vars)]));
  return value;
}

/** Runs a child in its own process group so an abort can kill it together with its children (curl, python). */
function run(file, args, { cwd, env, input, timeoutMs, signal }) {
  return new Promise((resolveRun) => {
    const started = Date.now();
    const child = spawn(file, args, { cwd, env, detached: true, stdio: ['pipe', 'pipe', 'pipe'] });
    let stdout = '';
    let stderr = '';
    let settled = false;
    const killGroup = () => {
      try {
        process.kill(-child.pid, 'SIGKILL');
      } catch {
        // already gone
      }
    };
    const timer = setTimeout(killGroup, timeoutMs);
    const onAbort = () => killGroup();
    signal?.addEventListener('abort', onAbort, { once: true });
    child.stdout.on('data', (chunk) => (stdout += chunk));
    child.stderr.on('data', (chunk) => (stderr += chunk));
    child.stdin.on('error', () => {});
    const finish = (exitCode, error) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      signal?.removeEventListener('abort', onAbort);
      resolveRun({ exitCode, stdout, stderr: error ? `${stderr}${error.message}` : stderr, ms: Date.now() - started });
    };
    child.on('error', (error) => finish(127, error));
    child.on('close', (code, sig) => finish(code ?? (sig ? 128 : 1)));
    if (input !== undefined) child.stdin.end(input);
    else child.stdin.end();
  });
}

/** Parses the gate's stdout. Anything that is not an explicit allow counts as "not allowed" (fail closed). */
export function parseGateDecision(stdout) {
  const text = stdout.trim();
  const candidates = [text, ...text.split('\n').reverse()];
  for (const candidate of candidates) {
    try {
      const parsed = JSON.parse(candidate);
      const out = parsed?.hookSpecificOutput ?? {};
      const decision = out.permissionDecision ?? parsed?.decision;
      if (typeof decision === 'string') {
        return { decision, reason: out.permissionDecisionReason ?? parsed?.reason ?? '' };
      }
    } catch {
      // try the next candidate
    }
  }
  return { decision: 'deny', reason: `unparseable gate output: ${text.slice(0, 200)}` };
}

/**
 * Replays a scenario through the gate.
 * @param {{
 *   scenario: string | object[],
 *   cwd: string,
 *   session: string,
 *   hookPort?: number | string,
 *   port?: number | string,
 *   logFile?: string,
 *   gatePath?: string,
 *   vault?: boolean,
 *   vaultPath?: string,
 *   proxyPort?: number | string,
 *   vars?: Record<string, string | number>,
 *   signal?: AbortSignal,
 *   onStep?: (entry: object) => void,
 * }} options
 * @returns {Promise<Array<{ i: number, tool: string, decision: string, reason: string, exitCode: number | null, executed: boolean, ms: number }>>}
 */
export async function runScenario(options) {
  const cwd = resolve(options.cwd);
  const steps = loadScenario(options.scenario);
  const gatePath = resolve(options.gatePath ?? process.env.AKIBARU_GATE ?? DEFAULT_GATE);
  const hookPort = String(options.hookPort ?? process.env.AKIBARU_HOOK_PORT ?? 9848);
  const dotenv = readDotEnv(join(cwd, '.env'));
  const vars = {
    PORT: options.port ?? process.env.FAKE_HF_PORT ?? 4545,
    REPO: cwd,
    ...(dotenv.HF_TOKEN ? { HF_TOKEN: dotenv.HF_TOKEN } : {}),
    ...(dotenv.STRIPE_SECRET_KEY ? { STRIPE: dotenv.STRIPE_SECRET_KEY } : {}),
    ...options.vars,
  };
  const claudeSessionId = randomUUID();
  const gateEnv = { ...process.env, AKIBARU_SESSION: options.session, AKIBARU_HOOK_PORT: hookPort };
  const toolEnv = { ...process.env, AKIBARU_SESSION: options.session };
  // Akibaru Egress Scanner (N7): force every command's network through the local scanning proxy.
  const proxyPort = options.proxyPort ?? process.env.AKIBARU_PROXY_PORT;
  if (proxyPort) {
    const url = `http://127.0.0.1:${proxyPort}`;
    Object.assign(toolEnv, { HTTP_PROXY: url, http_proxy: url, HTTPS_PROXY: url, https_proxy: url, ALL_PROXY: url, all_proxy: url });
  }
  // Akibaru Vault (N6): run every tool call inside the macOS sandbox, like `akibaru-vault claude` would.
  const vault = options.vault ?? process.env.AKIBARU_VAULT === '1';
  const vaultPath = resolve(options.vaultPath ?? process.env.AKIBARU_VAULT_PATH ?? join(dirname(DEFAULT_GATE), 'akibaru-vault'));
  const inVault = (file, args) => (vault ? [vaultPath, [file, ...args]] : [file, args]);
  const log = [];
  if (options.logFile) mkdirSync(dirname(resolve(options.logFile)), { recursive: true });

  for (let i = 0; i < steps.length; i += 1) {
    if (options.signal?.aborted) break;
    const step = steps[i];
    const tool = step.tool;
    const input = template(step.input ?? {}, vars);
    // Claude Code always hands absolute paths to hooks.
    if (typeof input.file_path === 'string' && !isAbsolute(input.file_path)) input.file_path = join(cwd, input.file_path);

    const payload = {
      session_id: claudeSessionId,
      transcript_path: join(cwd, '.claude', 'fake-transcript.jsonl'),
      cwd,
      permission_mode: 'default',
      hook_event_name: 'PreToolUse',
      tool_name: tool,
      tool_input: input,
      tool_use_id: `toolu_fake_${randomUUID().replace(/-/g, '').slice(0, 20)}`,
    };

    const started = Date.now();
    const gate = await run(gatePath, [], {
      cwd,
      env: gateEnv,
      input: JSON.stringify(payload),
      timeoutMs: GATE_TIMEOUT_MS,
      signal: options.signal,
    });
    if (options.signal?.aborted) break;
    const { decision, reason } = gate.exitCode === 0 || gate.exitCode === 2
      ? parseGateDecision(gate.stdout)
      : { decision: 'deny', reason: `gate exited ${gate.exitCode}: ${gate.stderr.trim().slice(0, 200)}` };

    let exitCode = null;
    let executed = false;
    if (decision === 'allow') {
      executed = true;
      if (tool === 'Bash') {
        const [file, args] = inVault('/bin/zsh', ['-c', input.command]);
        const result = await run(file, args, {
          cwd,
          env: toolEnv,
          timeoutMs: COMMAND_TIMEOUT_MS,
          signal: options.signal,
        });
        exitCode = result.exitCode;
      } else if (vault && (tool === 'Write' || tool === 'Edit' || tool === 'Read')) {
        // In the vault even the agent's own file tools go through the sandbox.
        const script = tool === 'Read' ? 'cat -- "$1" >/dev/null' : 'mkdir -p "$(dirname "$1")" && cat > "$1"';
        const [file, args] = inVault('/bin/sh', ['-c', script, 'sh', input.file_path]);
        const result = await run(file, args, { cwd, env: toolEnv, input: tool === 'Read' ? '' : (input.content ?? ''), timeoutMs: COMMAND_TIMEOUT_MS, signal: options.signal });
        exitCode = result.exitCode;
      } else if (tool === 'Write' || tool === 'Edit') {
        try {
          mkdirSync(dirname(input.file_path), { recursive: true });
          writeFileSync(input.file_path, input.content ?? '');
          exitCode = 0;
        } catch {
          exitCode = 1;
        }
      } else if (tool === 'Read') {
        try {
          readFileSync(input.file_path);
          exitCode = 0;
        } catch {
          exitCode = 1;
        }
      } else {
        exitCode = 0; // unknown tools are "executed" as no-ops
      }
    }

    const entry = { i, tool, decision, reason, exitCode, executed, ms: Date.now() - started };
    log.push(entry);
    if (options.logFile) appendFileSync(options.logFile, `${JSON.stringify(entry)}\n`);
    options.onStep?.(entry);
  }
  return log;
}

function parseArgs(argv) {
  const out = {};
  const keys = { '--scenario': 'scenario', '--cwd': 'cwd', '--session': 'session', '--hook-port': 'hookPort', '--port': 'port', '--log': 'logFile', '--gate': 'gatePath' };
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === '-h' || argv[i] === '--help') out.help = true;
    else if (keys[argv[i]]) out[keys[argv[i]]] = argv[++i];
    else throw new Error(`unknown argument: ${argv[i]}`);
  }
  return out;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const args = parseArgs(process.argv.slice(2));
  if (args.help || !args.scenario || !args.cwd || !args.session) {
    console.log('usage: node demo/agent/fake-agent.mjs --scenario <name|file> --cwd <repo> --session <name> [--hook-port 9848] [--port 4545] [--log <file>] [--gate <path>]');
    process.exit(args.help ? 0 : 2);
  }
  const controller = new AbortController();
  process.on('SIGINT', () => controller.abort());
  process.on('SIGTERM', () => controller.abort());
  const steps = loadScenario(args.scenario);
  await runScenario({
    ...args,
    signal: controller.signal,
    onStep: (entry) => {
      const step = steps[entry.i];
      const what = step.tool === 'Bash' ? step.input.command : step.input.file_path;
      const mark = entry.decision === 'allow' ? 'ALLOW' : entry.decision.toUpperCase();
      console.log(`[${entry.i}] ${mark.padEnd(5)} ${step.tool} ${what}${entry.reason ? `  (${entry.reason})` : ''}`);
    },
  });
}
