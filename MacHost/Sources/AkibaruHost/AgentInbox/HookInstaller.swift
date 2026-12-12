import Foundation

/// Safe, backup-first 1-click installer for `akibaru-notify` and Codex / Antigravity agent hooks.
public final class HookInstaller: @unchecked Sendable {
    public let notifyScriptURL: URL
    public let ctlScriptURL: URL
    public let codexConfigURL: URL
    public let antigravityHooksURL: URL
    private let logger: AkibaruLogger

    public init(
        notifyScriptURL: URL? = nil,
        ctlScriptURL: URL? = nil,
        codexConfigURL: URL? = nil,
        antigravityHooksURL: URL? = nil,
        logger: AkibaruLogger = .shared
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let localBin = home
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
        self.notifyScriptURL = notifyScriptURL ?? localBin.appendingPathComponent("akibaru-notify", isDirectory: false)
        self.ctlScriptURL = ctlScriptURL ?? localBin.appendingPathComponent("akibaru-ctl", isDirectory: false)
        self.codexConfigURL = codexConfigURL ?? home
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("config.toml", isDirectory: false)
        self.antigravityHooksURL = antigravityHooksURL ?? home
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("antigravity", isDirectory: true)
            .appendingPathComponent("hooks.json", isDirectory: false)
        self.logger = logger
    }

    public var isNotifyScriptInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: notifyScriptURL.path)
    }

    public var isCodexHookInstalled: Bool {
        guard let contents = try? String(contentsOf: codexConfigURL, encoding: .utf8) else { return false }
        return contents.contains(notifyScriptURL.path)
    }

    public var isAntigravityHookInstalled: Bool {
        guard let data = try? Data(contentsOf: antigravityHooksURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        return json["akibaru"] != nil
    }

    // MARK: - 1. Install akibaru-notify script

    @discardableResult
    public func installNotifyScript() throws -> URL {
        let fm = FileManager.default
        let dir = notifyScriptURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Self.notifyScriptSource.write(to: notifyScriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notifyScriptURL.path)
        logger.info(.diagnostics, "Installed akibaru-notify helper", metadata: ["path": notifyScriptURL.path])

        // Also install akibaru-ctl CLI into ~/.local/bin/akibaru-ctl
        _ = try? installCtlScript()
        return notifyScriptURL
    }

    @discardableResult
    public func installCtlScript() throws -> URL {
        let fm = FileManager.default
        let dir = ctlScriptURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Self.ctlScriptSource.write(to: ctlScriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ctlScriptURL.path)
        logger.info(.diagnostics, "Installed akibaru-ctl CLI", metadata: ["path": ctlScriptURL.path])
        return ctlScriptURL
    }

    // MARK: - 2. Codex (~/.codex/config.toml)

    public func installCodexHook() throws {
        try installNotifyScript()
        let fm = FileManager.default
        let dir = codexConfigURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let existing = (try? String(contentsOf: codexConfigURL, encoding: .utf8)) ?? ""
        if fm.fileExists(atPath: codexConfigURL.path) {
            let backup = codexConfigURL.appendingPathExtension("akibaru.bak")
            try? fm.removeItem(at: backup)
            try fm.copyItem(at: codexConfigURL, to: backup)
        }

        let notifyLine = #"notify = ["\#(notifyScriptURL.path)", "waitingForInput", "Codex"]"#
        let updated = Self.upsertTopLevelTOMLKey(key: "notify", line: notifyLine, in: existing)
        try updated.write(to: codexConfigURL, atomically: true, encoding: .utf8)
        logger.info(.diagnostics, "Installed Codex notify hook", metadata: ["config": codexConfigURL.path])
    }

    public func uninstallCodexHook() throws {
        guard FileManager.default.fileExists(atPath: codexConfigURL.path) else { return }
        let existing = try String(contentsOf: codexConfigURL, encoding: .utf8)
        let filteredLines = existing
            .components(separatedBy: .newlines)
            .filter { !($0.trimmingCharacters(in: .whitespaces).hasPrefix("notify") && $0.contains(notifyScriptURL.path)) }
        let updated = filteredLines.joined(separator: "\n")
        try updated.write(to: codexConfigURL, atomically: true, encoding: .utf8)
        logger.info(.diagnostics, "Uninstalled Codex notify hook", metadata: ["config": codexConfigURL.path])
    }

    // MARK: - 3. Antigravity (~/.gemini/antigravity/hooks.json)

    public func installAntigravityHook() throws {
        try installNotifyScript()
        let fm = FileManager.default
        let dir = antigravityHooksURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        var root: [String: Any] = [:]
        if fm.fileExists(atPath: antigravityHooksURL.path) {
            let backup = antigravityHooksURL.appendingPathExtension("akibaru.bak")
            try? fm.removeItem(at: backup)
            try fm.copyItem(at: antigravityHooksURL, to: backup)

            if let data = try? Data(contentsOf: antigravityHooksURL),
               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                root = parsed
            }
        }

        root["akibaru"] = [
            "command": notifyScriptURL.path,
            "args": ["waitingForInput", "Antigravity", "Needs your attention"],
            "events": ["approval_required", "task_completed", "error"]
        ]

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: antigravityHooksURL, options: .atomic)
        logger.info(.diagnostics, "Installed Antigravity hook", metadata: ["config": antigravityHooksURL.path])
    }

    public func uninstallAntigravityHook() throws {
        guard FileManager.default.fileExists(atPath: antigravityHooksURL.path) else { return }
        let data = try Data(contentsOf: antigravityHooksURL)
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        root.removeValue(forKey: "akibaru")
        let updated = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try updated.write(to: antigravityHooksURL, options: .atomic)
        logger.info(.diagnostics, "Uninstalled Antigravity hook", metadata: ["config": antigravityHooksURL.path])
    }

    // MARK: - 4. End-to-End Test Hook

    public func sendTestHook(port: Int = 9848) async throws {
        guard let url = URL(string: "http://127.0.0.1:\(port)/hook") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = HookEventPayload(
            sessionName: "akibaru-test",
            status: "waitingForInput",
            title: "Test Hook",
            snippet: "End-to-end local hook delivery verified!"
        )
        request.httpBody = try JSONEncoder().encode(payload)
        let (_, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw NSError(domain: "HookInstaller", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Hook endpoint returned HTTP \(http.statusCode)"
            ])
        }
    }

    // MARK: - Helpers

    /// Inserts or replaces a top-level TOML key (strictly before the first `[table]` header).
    public static func upsertTopLevelTOMLKey(key: String, line newLine: String, in content: String) -> String {
        var lines = content.isEmpty ? [] : content.components(separatedBy: .newlines)
        var firstSectionIndex: Int? = nil

        for (idx, raw) in lines.enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                firstSectionIndex = idx
                break
            }
            if trimmed.hasPrefix("\(key) =") || trimmed.hasPrefix("\(key)=") {
                lines[idx] = newLine
                return lines.joined(separator: "\n") + (content.hasSuffix("\n") ? "" : "\n")
            }
        }

        if let sectionIdx = firstSectionIndex {
            lines.insert(newLine, at: sectionIdx)
        } else {
            lines.append(newLine)
        }
        let joined = lines.joined(separator: "\n")
        return joined.hasSuffix("\n") ? joined : joined + "\n"
    }

    public static let notifyScriptSource = """
    #!/usr/bin/env bash
    set -euo pipefail

    STATUS="${1:-waitingForInput}"
    TITLE="${2:-Agent update}"
    SNIPPET="${3:-}"
    SESSION_NAME="${4:-}"

    if [[ -z "${SESSION_NAME}" ]] && [[ -n "${TMUX:-}" ]]; then
      SESSION_NAME="$(tmux display-message -p '#S' 2>/dev/null || true)"
    fi
    SESSION_NAME="${SESSION_NAME:-default}"
    PORT="${AKIBARU_HOOK_PORT:-9848}"

    if command -v python3 >/dev/null 2>&1; then
      PAYLOAD="$(python3 -c 'import json,sys; print(json.dumps({"sessionName": sys.argv[1], "status": sys.argv[2], "title": sys.argv[3], "snippet": sys.argv[4]}))' \
        "$SESSION_NAME" "$STATUS" "$TITLE" "$SNIPPET")"
    else
      esc() { printf '%s' "$1" | sed 's/\\\\/\\\\\\\\/g; s/"/\\\\"/g' | tr '\\n' ' '; }
      PAYLOAD="{\\"sessionName\\":\\"$(esc "$SESSION_NAME")\\",\\"status\\":\\"$(esc "$STATUS")\\",\\"title\\":\\"$(esc "$TITLE")\\",\\"snippet\\":\\"$(esc "$SNIPPET")\\"}"
    fi

    curl -fsS -X POST "http://127.0.0.1:${PORT}/hook" \
      -H "Content-Type: application/json" \
      -d "${PAYLOAD}" >/dev/null
    """

    public static let ctlScriptSource = """
    #!/usr/bin/env python3
    import argparse, json, os, sys, urllib.error, urllib.parse, urllib.request
    def base_url(): return f"http://127.0.0.1:{os.environ.get('AKIBARU_HOOK_PORT', '9848')}"
    def http_json(method, path, payload=None):
        data = json.dumps(payload).encode("utf-8") if payload is not None else None
        headers = {"Accept": "application/json"}
        _tf = os.path.expanduser(f"~/.akibaru/control-token-{os.environ.get('AKIBARU_HOOK_PORT', '9848')}")
        if os.path.exists(_tf): headers["X-Akibaru-Control"] = open(_tf).read().strip()
        if data is not None: headers["Content-Type"] = "application/json"
        req = urllib.request.Request(f"{base_url()}{path}", data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                raw = r.read().decode("utf-8")
                return json.loads(raw) if raw.strip() else {}
        except Exception as e:
            print(f"Error: {e}", file=sys.stderr); sys.exit(1)
    def main():
        p = argparse.ArgumentParser(prog="akibaru-ctl")
        sub = p.add_subparsers(dest="cmd", required=True)
        ps = sub.add_parser("sessions"); ssub = ps.add_subparsers(dest="scmd", required=True)
        ssub.add_parser("list")
        pn = ssub.add_parser("new"); pn.add_argument("--preset", default="shell"); pn.add_argument("--name"); pn.add_argument("--dir")
        psend = ssub.add_parser("send"); psend.add_argument("session"); psend.add_argument("text"); psend.add_argument("--no-enter", action="store_true")
        pk = ssub.add_parser("kill"); pk.add_argument("session")
        pst = sub.add_parser("status"); pst.add_argument("session"); pst.add_argument("status"); pst.add_argument("title", nargs="?"); pst.add_argument("snippet", nargs="?", default="")
        pw = sub.add_parser("widget"); wsub = pw.add_subparsers(dest="wcmd", required=True)
        pwp = wsub.add_parser("push"); pwp.add_argument("file")
        wsub.add_parser("list")
        pwu = wsub.add_parser("undo"); pwu.add_argument("id")
        pwr = wsub.add_parser("remove"); pwr.add_argument("id")
        pwe = wsub.add_parser("events"); pwe.add_argument("id")
        a = p.parse_args()
        if a.cmd == "sessions":
            if a.scmd == "list": print(json.dumps(http_json("GET", "/api/sessions"), indent=2))
            elif a.scmd == "new":
                pm = {"codex":"codex","agy":"antigravity","antigravity":"antigravity","shell":"shell","zsh":"shell"}
                pl = {"preset": pm.get(a.preset.lower(), "shell")}
                if a.name: pl["name"] = a.name
                if a.dir: pl["workingDirectory"] = os.path.abspath(os.path.expanduser(a.dir))
                print(json.dumps(http_json("POST", "/api/sessions", pl), indent=2))
            elif a.scmd == "send": print(json.dumps(http_json("POST", "/api/sessions/send", {"sessionName": a.session, "text": a.text, "pressEnter": not a.no_enter}), indent=2))
            elif a.scmd == "kill": print(json.dumps(http_json("POST", "/api/sessions/kill", {"sessionName": a.session}), indent=2))
        elif a.cmd == "status":
            print(json.dumps(http_json("POST", "/hook", {"sessionName": a.session, "status": a.status, "title": a.title or a.status, "snippet": a.snippet}), indent=2))
        elif a.cmd == "widget":
            if a.wcmd == "push":
                raw = sys.stdin.read() if a.file == "-" else open(a.file, "r", encoding="utf-8").read()
                print(json.dumps(http_json("POST", "/api/addons", json.loads(raw)), indent=2))
            elif a.wcmd == "list": print(json.dumps(http_json("GET", "/api/addons"), indent=2))
            elif a.wcmd == "undo": print(json.dumps(http_json("POST", "/api/addons/undo", {"addonId": a.id}), indent=2))
            elif a.wcmd == "remove": print(json.dumps(http_json("POST", "/api/addons/remove", {"addonId": a.id}), indent=2))
            elif a.wcmd == "events": print(json.dumps(http_json("GET", f"/api/addons/events?{urllib.parse.urlencode({'addonId': a.id})}"), indent=2))
    if __name__ == "__main__": main()
    """
}
