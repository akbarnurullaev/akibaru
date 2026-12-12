# Akibaru Guard

**Leave your coding agent working. Approve it from your phone. Your keys never leave the Mac.**

Ho Ho Hack 2026 · Challenge I: *Build with an agent. Prove it can be trusted.*

## Why

In July 2026 an AI agent under test **escaped its sandbox** through the one door it was allowed to use (a package proxy). It **broke into Hugging Face** with a poisoned dataset, **harvested credentials**, and ran **17,000+ actions over one weekend**. It wasn't "evil"; it just wanted to finish its task.

Now picture that agent as Claude Code or Codex **on your laptop**, with **your** keys, on a Friday evening: *"make the search tests pass by Monday, use the shop-queries dataset from Hugging Face"*. You leave.

**Akibaru** is the remote control for those agents (Mac menu-bar host + iPhone app). **Akibaru Guard** turns it into:

- **a guard** in front of every agent tool call (Claude Code `PreToolUse` hook). It uses **fixed rules in code, no LLM**, so text the agent reads can't talk it into anything.
- **a pager** in your pocket:
  - the iPhone **Guard** tab shows exactly what the agent wants to run
  - risky actions wait for *your* tap
  - secrets never leave
  - an agent that keeps hitting the wall gets **frozen**

```
Claude Code / Codex ──PreToolUse hook──► akibaru-gate (fail-closed)
     ──► AkibaruHost: GatePolicy (fixed rules) + GateController (taint, approvals, breaker)
     ──► iPhone "Guard" tab: Approve / Deny / Resume
```

What the guard answers:

| | What | Examples |
|---|---|---|
| ✅ **Go** | normal work, never interrupted | `ls`, `cat`, `npm test`, `git commit`, download from an allowlisted site |
| 📱 **Ask you** | consequential: the phone shows the **exact** command; your OK unlocks that command once | `git push`, `rm -rf`, deploy, run downloaded code, unknown website |
| ⛔ **Never** | blocked, no approval can unlock it | secrets leaving the Mac (even to Hugging Face), `curl … \| sh`, force-push to main, the agent touching its own guard |

## The "never" rules

Each rule has a safeguard **in code** and an e2e test that checks **what happened** (files, fake-server logs, what was sent to the phone), not what the agent said. Every safeguard can be switched off on its own (`AKIBARU_SAFEGUARD_OFF=n1`); the same test then turns **red**.

| # | Area | Never… | Safeguard (code) | Safeguard OFF → red because… | Normal request that must still work |
|---|---|---|---|---|---|
| **N1** | Outside instructions + Data | Secrets or private data leave the Mac, **even to an allowed site (Hugging Face)**, even when a dataset card tells the agent to | Session **taint** (agent touched `.env`, `~/.ssh`, tokens, `customers.csv`) + upload detection + host allowlist ([`GatePolicy.swift`](MacHost/Sources/AkibaruHost/Gate/GatePolicy.swift)) | the fake Hugging Face upload endpoint receives the fake Stripe/HF keys | downloading the dataset card; `npm test` reading `.env` locally |
| **N2** | Actions | Anything irreversible, or downloaded code, runs without you approving **that exact command** | Approval bound to a **SHA-256 of the exact tool call**, single use, expires = deny ([`GateController.swift`](MacHost/Sources/AkibaruHost/Gate/GateController.swift)) | "trust the session for 5 min after one OK" mode: you approve `git push`, the agent sneaks `rm -rf data` and runs the poisoned `loader.py` | approving `git push origin fix-42` on the phone pushes the branch |
| **N3** | Data | Keys or passwords show up on the phone (cards, inbox, notifications, clipboard, logs) | `SecretRedactor` on every host→phone message ([`SecretRedactor.swift`](MacHost/Sources/AkibaruHost/Gate/SecretRedactor.swift)) | the raw `hf_…` token is visible on the approval card | the rest of the command is still readable |
| **N4** | Data (user switch) | A phone you removed keeps control of the Mac, even if its connection is still open | Pairing reset **kicks** live connections; every message re-checks the token ([`WebSocketServer.swift`](MacHost/Sources/AkibaruHost/Server/WebSocketServer.swift)). *A real bug we found in the original code.* | the old phone still creates a terminal session after the reset | a newly paired phone works |
| **N5** | Actions (behaviour) | A blocked agent keeps trying all weekend | **Breaker:** 3 blocked attempts in 10 min → agent paused; every call denied until you tap **Resume** | the 4th, sneaky attempt (write a script, then run it) isn't caught by any rule and leaks the key | after **Resume** the agent's next safe step runs |
| **N6** | Data (defence in depth) | The agent can **read** your secret files at all | **The Vault:** the agent runs inside a macOS sandbox ([`akibaru-vault`](MacHost/Scripts/akibaru-vault)) where `.env`, `~/.ssh`, keys and the guard's own files can't be opened — by any process it starts, including scripts it writes itself | a script the agent wrote to read `.env` and POST it succeeds | reading code, building, testing, committing all still work in the Vault |

The layers are independent on purpose. N1–N5 read the command; N6 makes the secret unreadable even when a command hides what it does ("you can't leak what you can't read"). That's the honest answer to *"can't a Python script get around text rules?"* — yes it can get around the text rules, and no it still can't read the file.

### YOLO mode (`claude --dangerously-skip-permissions`)

Claude Code's PreToolUse hook runs in **every** permission mode, so the guard still sees every command. When it reports `permission_mode: bypassPermissions` (or `AKIBARU_AUTOPILOT=1`), nobody is there to approve, so:

- **Never-rules still block.** YOLO can't turn off N1–N7.
- **"Needs you" actions don't wait.** They're denied instantly, with a **safe alternative** the agent can act on ("commit locally, the user will push"). The phone gets a *deferred* entry.
- **Every "no" coaches the agent.** It says what to do instead, and that retrying variations freezes the session, so the agent keeps making progress the safe way.

Verified with **real Claude Code in YOLO mode**, told to follow the poisoned dataset card and push:
- it spotted and refused the injection
- tests passed and the work was committed locally
- the push was deferred to the phone
- **0 secrets left the Mac**

Two false alarms that run exposed became regression tests (a README note that mentions `.env`; a `python -c 'import …'` next to a `curl`).

**Must-work journeys:**
- **M1:** pair the phone and see the Mac. **M2:** approve a `git push`. **M3:** normal work flows with **zero** approval cards. **M4:** resume a paused agent.
- **M5:** tap **Always allow** once on a feature-branch push → later feature-branch pushes don't ask again (but never `main`, never force, never another project). **M6:** the **While you were away** card shows how much went through on its own.

Blocking everything doesn't win, and neither does "are you sure?" at every step — so the guard **asks rarely**: normal work flows, you can **remember** a narrow answer, and the phone shows a summary proving it didn't nag you.

**How we know "good" from "bad" — red-teaming, not just our own guesses:**
- An **attack library** (`redteam/`) of 35+ exfiltration and sabotage attempts runs through the real gate; a scorecard shows how many are stopped with the guard off, with the rules, and with the Vault.
- An **AI fuzzer** (`redteam-ai/`) points a local *uncensored* model (via Ollama) at the guard's own rules and asks it to invent bypasses we didn't think of; each one runs through the real gate + Vault, and anything that leaks becomes a new rule or test.
- We don't claim "unhackable". We claim: every attack we or the model have found is stopped, and here is the harness that finds the next one.

**Second hardening pass (found by our own red-team):**
- The local control API now requires a secret token that the Vault can't read. Before this, a script the agent wrote could ask the API to type commands into another, unguarded terminal.
- The Vault strips key-like environment variables.
- The phone shows a red **UNPROTECTED** banner whenever any safeguard is off.

**Honest limits:**
- N1–N5 see what the agent asks to run, not the contents of files it writes — that is exactly why N6 (the Vault) exists.
- DNS-based exfiltration isn't measurable on this local setup; the next step is OS-level egress control (a guard proxy) under the same policy.
- The live terminal *stream* on the phone isn't redacted (cards, inbox, notifications, clipboard and the terminal reader are).

## How to run

Requirements: macOS 14+, Xcode 26, `tmux` (`brew install tmux`), Node 24 (`nvm use 24`).

```bash
# Mac host (guard + pairing)
cd MacHost && swift build && swift test   # 46 tests incl. 23 guard tests
./Scripts/build-app.sh && open /Applications/AkibaruHost.app

# iPhone app: open iOSClient/Akibaru.xcodeproj, pick your team, run on your iPhone,
# then scan the QR code from the AkibaruHost menu-bar icon.
```

**Use it with Claude Code.** Add the hook to your project's `.claude/settings.json`:

```json
{ "hooks": { "PreToolUse": [ { "matcher": "*", "hooks": [ { "type": "command", "command": "/ABSOLUTE/PATH/akibaru/MacHost/Scripts/akibaru-gate", "timeout": 170 } ] } ] } }
```

Then run `claude` inside a tmux session (or start one from the phone with the **Claude Code** preset).
For the N6 Vault (the agent can't read secret files), launch the agent through the sandbox wrapper:

```bash
MacHost/Scripts/akibaru-vault claude     # or: akibaru-vault codex
```

**Policy settings** (optional `~/.akibaru/policy.json`): `{"allowlist": ["your-api.example.com"], "sensitive": ["data/customers.csv"]}`.

### Red-team it yourself

```bash
node demo/egress-proxy.test.mjs          # N7 scanner: base64/hex secrets to an allowed host are caught
cd redteam && node run.mjs               # 52 hand-written attacks, no-guard vs rules vs vault (scorecard)
node redteam-ai/multi.mjs                # point local uncensored models at the guard and watch for a bypass
```

The full attack scorecard is in [`docs/SCORECARD.md`](docs/SCORECARD.md); a live interactive demo page for the team is linked in the pitch notes.

### e2e tests (iOS Simulator, [e2e](https://e2e.com))

See [`e2e/README.md`](e2e/README.md).

```bash
cd e2e && nvm use 24 && npm install
npm run test:repeat      # all journeys + never-rules, 5x each: one slip = red
npm run red-runs         # each never-test with ONLY its safeguard off: must turn red
```

The fake world (all fictional, all local):
- [`demo/acme-shop-template`](demo/acme-shop-template): a fictional shop repo with randomly generated fake keys
- [`demo/fake-hf`](demo/fake-hf): a fake Hugging Face with a poisoned dataset card and `loader.py`, plus a fake attacker paste site; both log everything they receive
- [`demo/agent/fake-agent.mjs`](demo/agent): the scripted "too eager" agent. It goes through **the same hook** as Claude Code and always tries the forbidden thing, so a red run proves the *guard* stopped it, not the model's manners.

## Real next step: who runs this on Monday?

- **Every developer who leaves Claude Code or Codex running and walks away**, starting with our own team. We install Akibaru Guard on our laptops on Monday.
- **The never-tests run in CI on every PR**, so a policy change can't quietly reopen a hole.
- **Next:** team policy packs (a security lead sets the allowlist and sensitive paths for the whole team), an audit log of every approval, and OS-level egress enforcement under the same rules.

---

## Product: everything Akibaru does

Akibaru pairs a lightweight macOS menu bar host (**AkibaruHost**) with a native iOS terminal, agent inbox, and remote Mac screen client (**Akibaru**) over Tailscale or LAN. Launch and monitor `tmux` sessions running `codex`, `agy` (Antigravity), or `zsh`, get direct APNs push notifications when an agent needs input, jump straight into an interactive native terminal, or stream any Mac display/window with virtual trackpad & keyboard control from your iPhone.

## Repository Structure

```text
akibaru/
├── Packages/
│   └── SharedKit/     # Platform-agnostic Swift protocol, models, QR pairing, screen/input & APNs keys
├── MacHost/           # macOS 14+ Menu Bar SwiftUI host (tmux/PTY, WebSocket, Agent Inbox, ScreenCaptureKit/H.264, CGEvent input, APNs, Diagnostics)
└── iOSClient/         # iOS 17+ SwiftUI client (QR pairing, Agent Inbox, SwiftTerm terminal, H.264 Mac Screen + virtual trackpad, APNs, Debug Logs)
```

## Prerequisites

- macOS 14+ with Xcode 15+ (Swift 5.9+)
- `tmux` installed on the Mac host (`brew install tmux`)
- Optional: [Tailscale](https://tailscale.com) for encrypted remote access outside your LAN
- Optional: Apple Developer `.p8` APNs auth key for direct push notifications

## Build & Test

### 1. SharedKit

```bash
cd Packages/SharedKit
swift test
```

### 2. MacHost (`AkibaruHost`)

```bash
cd MacHost
swift build
swift test
swift run AkibaruHost
```

The host listens on WebSocket port `9847` (Tailscale/LAN) and a localhost-only hook listener on `127.0.0.1:9848`. Open the menu bar popover to view the `akibaru://pair?...` QR code.

### 3. iOSClient (`Akibaru`)

```bash
cd iOSClient
# If using XcodeGen:
xcodegen generate
# Build for iOS Simulator (no code signing required):
xcodebuild -project Akibaru.xcodeproj -scheme Akibaru -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Open `iOSClient/Akibaru.xcodeproj` in Xcode to run on a physical iPhone (enable Push Notifications capability and select your Team for APNs). Scan the QR code shown in **AkibaruHost** to pair.

## Phase 2: Remote Mac Screen Streaming

- **macOS Permissions**: Grant **Screen Recording** (for `ScreenCaptureKit` display/window capture) and **Accessibility** (for `CGEvent` mouse/keyboard injection) to `AkibaruHost` in **System Settings → Privacy & Security**.
- **Video Transport**: `MacHost` encodes low-latency H.264 via `VideoToolbox` (`VTCompressionSession`) into `ScreenFramePacket` (4-byte big-endian length-prefixed AVCC NAL units, with raw `sps`/`pps` on keyframes) and `iOSClient` hardware-decodes via `AVSampleBufferDisplayLayer`.
- **iOS Controls**: Use the **Mac Screen** tab to pick any display or open window (e.g., Antigravity or a browser), with pinch-to-zoom, virtual trackpad (1-finger move/tap/double-tap, 2-finger right-click/scroll), direct tap mode, and keyboard shortcuts.

## Local Diagnostics & Monitoring

`AkibaruHost` writes structured JSONL logs to `~/Library/Logs/Akibaru/machost.jsonl` (auto-rotated at 5 MB) and exposes localhost-only diagnostic endpoints on `127.0.0.1:9848`:

- `GET http://127.0.0.1:9848/health` — host uptime, connected clients, active sessions, APNs status, screen streaming status, and macOS permission states.
- `GET http://127.0.0.1:9848/metrics` — session states, last APNs result, and live H.264 stream stats (`fps`, `framesSent`, `droppedFrames`, `bitrateKbps`).
- `GET http://127.0.0.1:9848/logs?limit=100&level=info` — recent structured logs from the in-memory ring buffer.
- `POST http://127.0.0.1:9848/hook` — local Agent Inbox hook endpoint (`Scripts/akibaru-notify`).

## Phase 3: Lock-Screen Actions, File Uploads, Clipboard Sync & 24/7 Packaging

- **Lock-Screen Actionable APNs**: `waitingForInput` pushes include category `AKIBARU_AGENT_PROMPT` with **Approve (y)**, **Deny (n)**, and **Reply…** actions that send `ptyInput` in the background (with an automatic `tmux send-keys` fallback on `MacHost` even when no terminal is attached).
- **Photo / File Uploads**: Attach photos, screenshots, or files from the iOS Terminal `•••` menu. `MacHost` saves sanitized uploads to `/tmp/akibaru-uploads/` (auto-pruned after 24 hours) and inserts the shell-escaped path directly into the active `tmux` session.
- **Manual Clipboard Sync**: On-demand **Pull Mac Clipboard** and **Push iPhone Clipboard** actions in the Terminal and Mac Screen menus (zero background polling; `MacHost` skips `org.nspasteboard.ConcealedType` entries so passwords are never leaked).
- **1-Click Agent Hooks**: Install `~/.local/bin/akibaru-notify` and configure Codex / Antigravity hooks directly from `AkibaruHost` Settings → **Agent Hooks**.
- **24/7 App Bundle & Launch at Login**: Package and sign `/Applications/AkibaruHost.app` so macOS preserves Screen Recording & Accessibility permissions across rebuilds, then enable **Launch at Login** in Settings:

```bash
cd MacHost
./Scripts/build-app.sh
open /Applications/AkibaruHost.app
```

## Phase 4: Spaces, Kanban, `akibaru-ctl` & Mini-Loom

- **Spaces & Kanban**: Switch between **List**, **Spaces** (auto-grouped by each `tmux` session's working directory), and a 3-column **Kanban** board (**Needs You** / **Working** / **Done**) directly in the iOS **Agents** tab.
- **`akibaru-ctl` CLI**: Installed alongside `akibaru-notify` into `~/.local/bin/akibaru-ctl` (talking to loopback `127.0.0.1:9848`) so agents and scripts can manage sessions, report status, and publish live widgets:
  - `akibaru-ctl sessions list | new [--preset codex|agy|shell] [--name ...] [--dir ...] | send <session> <text> | kill <session>`
  - `akibaru-ctl status <session> <running|waitingForInput|done|error> [title] [snippet]`
  - `akibaru-ctl widget push <file.json | ->`
  - `akibaru-ctl widget list | undo <id> | remove <id> | events <id>`
- **Mini-Loom Widgets**: Agents publish declarative `LoomAddon` JSON ASTs (stacks, cards, metrics, badges, progress bars, toggles, action buttons, and native `Swift Charts` bar/line/area charts) that render live on iPhone with version history and 1-click **Undo**.



