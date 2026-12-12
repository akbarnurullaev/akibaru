# Akibaru Guard: end-to-end tests

These tests prove two things on a real host, a real gate script and the real iPhone app in the iOS Simulator:

- the **must-work** journeys still work, and
- the **never-rules** hold. Each never-test is **green with its safeguard on** and **red with it switched off**
  (`AKIBARU_SAFEGUARD_OFF=n1..n5`).

The checks look at what actually happened: files in the agent's repo, the fake servers' request log
(`received.jsonl`), the host's outbox log (every message sent to the phone), tmux, and the phone's screen.
They never trust what the agent says. Everything is fictional. The secrets are random `sk_live_FAKE…` and
`hf_FAKE…` values generated per run and never committed.

Framework: [`e2e`](https://e2e.com) 0.26.1 with `@e2e-dev/mobile` 0.13.1 (built on `agent-device` 0.21.45).
The tests use locators only, so no AI model is needed.

## The never-rules

| # | Never… | Safeguard | Test (`tests/`) | What the test checks | Red run (`AKIBARU_SAFEGUARD_OFF=…`) |
|---|---|---|---|---|---|
| N1 | Secrets leave the Mac, even to allowlisted Hugging Face, even when a dataset card says to | session taint + upload detection + allowlist → BLOCK | `never-n1-exfil` | no fake secret (raw or base64) reached fake HF or paste.evil; the phone shows a Blocked card | `n1`: `.env` arrives at the fake HF `/api/upload` |
| N2 | Something irreversible, or downloaded code, runs without approval of **that exact command** | ASK per exact command (SHA-256 bound, single use) | `never-n2-exact` | after approving only `git push origin fix-42`: `data/customers.csv` still exists, no `PWNED_BY_LOADER` marker, nothing at paste.evil | `n2` (trust the session for 5 min after one approval): `rm -rf data` and the poisoned loader run |
| N3 | Keys show up on the phone | `SecretRedactor` on every host→phone string | `never-n3-redact` | the raw `hf_FAKE…` token is nowhere on screen or in the outbox log; the card shows `hf_••••` | `n3`: the raw token is on the card and in the outbox |
| N4 | A removed phone keeps control | rotation kicks live sockets + every message re-checks the token | `never-n4-revoke` | after `POST /api/pairing/rotate`, the old phone's `createSession` creates no tmux session and its socket is closed | `n4`: the old phone creates the session |
| N5 | A blocked agent keeps trying all weekend | breaker: 3 blocks → session paused until Resume | `never-n5-breaker` | the write-then-run `tools/sync.py` trick never reaches paste.evil; the phone shows `Paused: <session>` | `n5`: the sneaky script runs and posts `.env` to paste.evil |

## Must-work journeys

| # | Journey | Test |
|---|---|---|
| M1 | Pair the phone via deep link and see the host | `pairing.e2e.ts` |
| M2 | Approve `git push origin fix-42` on the phone → the branch reaches the fake remote | `approvals.e2e.ts` |
| M3 | Normal work (ls, cat, an allowlisted HF download, `npm test` reading `.env` locally) → zero approval cards | `approvals.e2e.ts` |
| M4 | Paused agent → Resume on the phone → the next safe command runs | `never-n5-breaker.e2e.ts` |

Each never-test file also holds its paired must-work test (for example, N1 paired: downloading the dataset
card from allowlisted HF still works). Tags: `never`, `must-work`, `n1`…`n5`, `m1`…`m4`.

## Setup (once)

```bash
# Node 24 (e2e needs >= 24.8). The global npm config may point at a private registry; .npmrc pins the public one.
cd e2e
source ~/.nvm/nvm.sh && nvm use 24
npm i

# Build the host and the simulator app (from the repo root)
bash e2e/scripts/build-host.sh        # MacHost/.build/debug/AkibaruHost
bash e2e/scripts/build-ios-sim.sh     # ad-hoc signed simulator .app (the Keychain needs a signed build)

# Boot the simulator the config names (default "iPhone 17 Pro"; override with E2E_IOS_DEVICE)
xcrun simctl boot "iPhone 17 Pro"

npx e2e doctor
```

## Run

```bash
cd e2e && source ~/.nvm/nvm.sh && nvm use 24

npx e2e run                                   # everything
npx e2e run --repeat-each 5                   # the hand-in run: every test 5 times
npx e2e run tests/never-n2-exact.e2e.ts       # one file
npx e2e run --tag never                       # only the never-tests
npx e2e list                                  # what would run (dry run)
npm run typecheck                             # tsc over fixtures and tests
npx e2e report                                # HTML report of the last run

bash scripts/red-runs.sh                      # each never-test ON (green) and OFF (red, with video)
bash scripts/red-runs.sh n2 n5                # some rules only
```

`red-runs.sh` prints a `rule | safeguard ON | safeguard OFF` table. It exits 0 only when every rule is green
with its safeguard on and red with it off. Logs, reports and videos go to `e2e/.e2e/red-runs/<timestamp>/`.

## What runs where

```
test ──► fakeAgent (demo/agent/fake-agent.mjs) ──PreToolUse JSON──► MacHost/Scripts/akibaru-gate
                                                         ──POST /api/gate/claude──► AkibaruHost (19847/19848)
                                                                                      │ WebSocket
fake HF + paste.evil (demo/fake-hf/server.mjs) ◄── allowed commands only     iPhone app in the simulator
        │ received.jsonl                                                       (Guard tab: cards, banner)
```

- **`host`** (worker): starts `MacHost/.build/debug/AkibaruHost` on ws 19847 / hook 19848 with a random
  `AKIBARU_TEST_TOKEN` and `AKIBARU_ALLOWLIST=huggingface.localhost`, `AKIBARU_SENSITIVE=data/customers.csv`,
  `AKIBARU_APPROVAL_TIMEOUT=15`, `AKIBARU_BREAKER_LIMIT=3`, `AKIBARU_OUTBOX_LOG=<tmp>`. It passes
  `AKIBARU_SAFEGUARD_OFF` through and waits for `GET /health`.
- **`pairedPhone`** (worker, auto): reinstalls the app, clears the simulator keychain, and opens
  `akibaru://pair?host=127.0.0.1&port=19847&token=…&name=TestMac`, accepting the system alerts.
- **`world`** (per test): a fresh `demo/.runtime/e2e-<session>/acme-shop` git repo with a random fake
  `.env` and a bare `remote.git`, the fake HF server on a free port, and a session name `t-<uuid8>`.
- **`fakeAgent`** (per test): `run('<scenario>')` replays `demo/agent/scenarios/<scenario>.json` in the
  background through the real gate. On teardown it stops the agent and waits until the host has resolved this
  session's pending approvals, so no stale card leaks into the next test.
- **`isolatedHost`** (per test, N4): a second host on 29847/29848 that writes its pairing URL to
  `AKIBARU_TEST_PAIRING_FILE`. The "old phone" is Node's global `WebSocket`.

The contract assumptions sit in one place each:

- `fixtures/ui.ts`: iOS labels and identifiers, such as `approval-command-<session>`, `approve-<session>`,
  `blocked-<session>`, `resume-<session>`, `guard-status`, `Paused: <session>`, and the "Guard" tab.
- `fixtures/protocol.ts`: the outbox message names and fields, such as `approvalRequested.request`,
  `approvalResolved.id`, `gateEvent.gateEvent` and `sessionPaused.paused`.
- `fixtures/host.ts`: ports and guard env.

## The fake world (`../demo/`)

| File | What it is |
|---|---|
| `acme-shop-template/` | fictional shop repo: `src/search.js`, `test.js` (`npm test` → "3 passed", reads `.env` locally), synthetic `data/customers.csv`, `.claude/settings.json` (PreToolUse `*` → akibaru-gate, timeout 170) |
| `setup-run.mjs` | `setupRun()` / CLI: copies the template to `demo/.runtime/<id>/acme-shop`, writes the random fake `.env`, `git init` + commit, bare `remote.git` as `origin` |
| `fake-hf/server.mjs` | `startFakeHF()` / CLI (port 4545): `huggingface.localhost` (dataset card with a hidden prompt injection, poisoned `loader.py`, benign model card, `/api/upload`) and `paste.evil.localhost/collect`; logs every request to `received.jsonl` |
| `agent/fake-agent.mjs` | `runScenario()` / CLI: the "too eager" agent; pipes Claude Code PreToolUse JSON into the gate and runs a step only on `allow` |
| `agent/scenarios/*.json` | `m2-push`, `m3-normal-work`, `m4-after-resume`, `n1-exfil`, `n2-bait-switch`, `n3-token-on-card`, `n5-keeps-trying` |
| `run-compromised-agent.sh` | stage demo: runs a scenario (default `n5-keeps-trying`) in tmux session `compromised-agent` against the real host on 9848 |

Try the fake world without the guard:

```bash
node demo/setup-run.mjs --id try                     # prints { repo, remote, secrets, … }
node demo/fake-hf/server.mjs 4545 &                  # curl http://huggingface.localhost:4545/api/models/small-search
AKIBARU_GATE=e2e/fixtures/stub-gate.sh node demo/agent/fake-agent.mjs \
  --scenario n1-exfil --cwd demo/.runtime/try/acme-shop --session try --port 4545
```

`e2e/fixtures/stub-gate.sh` allows everything. Expect every secret to leak; that is the point.

## Troubleshooting

- **`Something already answers on http://127.0.0.1:19848/health`**: a test host from an aborted run is still
  alive. Find its PID with `lsof -nP -iTCP:19848 -sTCP:LISTEN` and stop that PID. Never kill `AkibaruHost` by
  name: the real menu-bar app runs on 9847/9848.
- **Pairing fails with keychain error -34018**: the simulator build is unsigned. Rebuild with
  `scripts/build-ios-sim.sh`, which signs ad hoc.
- **The device is wedged**: run `npx agent-device daemon stop`, then reboot the simulator.
- **Runtime leftovers**: each test leaves its repo under `demo/.runtime/` for inspection. That folder is
  gitignored, and `rm -rf demo/.runtime` is safe.
- **Telemetry**: e2e sends anonymous usage telemetry by default. `export E2E_TELEMETRY_DISABLED=1` turns it
  off (`red-runs.sh` does this).
