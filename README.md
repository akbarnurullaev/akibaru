# Akibaru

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



