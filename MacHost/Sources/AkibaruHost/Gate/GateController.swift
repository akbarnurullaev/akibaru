import Foundation
import CryptoKit
import SharedKit

/// The answer the agent's hook gets back.
public struct GateDecision: Sendable, Equatable {
    public let allow: Bool
    public let reason: String

    public static func allow(_ reason: String) -> GateDecision { GateDecision(allow: true, reason: reason) }
    public static func deny(_ reason: String) -> GateDecision { GateDecision(allow: false, reason: reason) }
}

/// Akibaru Guard: applies `GatePolicy` to every agent tool call, holds "needs you" calls until the phone
/// decides (bound to the exact command by hash, single use), pauses agents that keep hitting the wall (N5),
/// and broadcasts everything (redacted, N3) to the phone.
public final class GateController: @unchecked Sendable {
    public let config: SafeguardConfig
    public let redactor: SecretRedactor
    /// Sends a message to every authenticated phone.
    public var broadcast: (@Sendable (ServerMessage) -> Void)?

    private let logger: AkibaruLogger
    private let now: @Sendable () -> Date
    private let timerQueue = DispatchQueue(label: "com.akibaru.host.gate.timers")
    private let lock = NSLock()

    private struct SessionState {
        var tainted = false
        var blocks: [Date] = []
        var paused: PausedSessionInfo?
        var trustedUntil: Date?
    }

    private struct Pending {
        let info: ApprovalRequestInfo
        let request: GateRequest
        let completion: @Sendable (GateDecision) -> Void
    }

    private var sessions: [String: SessionState] = [:]
    private var pending: [String: Pending] = [:]
    private var events: [GateEventInfo] = []
    private let maxEvents = 30
    /// "Always allow" rules: narrow, per project, expiring. They only ever skip a normal-risk question.
    private var rules: [RememberedRule] = []
    private let rulesFile: URL?
    /// "While you were away" counters (reset when the last phone disconnects).
    private var stats: GuardStats

    public init(
        config: SafeguardConfig,
        logger: AkibaruLogger = .shared,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.config = config
        self.redactor = SecretRedactor(enabled: config.isOn(.n3))
        self.logger = logger
        self.now = now
        self.rulesFile = config.rulesFilePath.map { URL(fileURLWithPath: $0) }
        self.stats = GuardStats(since: now())
        self.rules = RememberedRules.load(from: rulesFile, now: now())
    }

    // MARK: - Agent side

    /// Decides on one tool call. `completion` is called exactly once, possibly much later
    /// (after the user answers on the phone, or after the approval timeout).
    public func handle(_ request: GateRequest, completion: @escaping @Sendable (GateDecision) -> Void) {
        let display = redactor.redact(request.displayCommand)
        let logDisplay = SecretRedactor.redactAlways(String(request.displayCommand.prefix(200)))

        lock.lock()
        var state = sessions[request.sessionName] ?? SessionState()

        // N5: a paused agent gets nothing until the user resumes it.
        if config.isOn(.n5), let paused = state.paused {
            lock.unlock()
            logger.info(.gate, "Denied call from paused session", metadata: ["session": request.sessionName, "command": logDisplay])
            completion(.deny("Akibaru Guard paused this agent after \(paused.blockedCount) blocked attempts. Ask the user to resume it on their phone."))
            return
        }

        let result = GatePolicy.evaluate(request, tainted: state.tainted, config: config)
        if result.taints {
            state.tainted = true
        }

        switch result.verdict {
        case .allow:
            sessions[request.sessionName] = state
            stats.onTheirOwn += 1
            let statsCopy = stats
            lock.unlock()
            send(.guardStats(statsCopy))
            completion(.allow("Allowed by Akibaru Guard."))

        case .block(let reason):
            let t = now()
            state.blocks = state.blocks.filter { t.timeIntervalSince($0) < config.breakerWindow } + [t]
            var pausedInfo: PausedSessionInfo?
            if config.isOn(.n5), state.blocks.count >= config.breakerLimit {
                let minutes = max(1, Int(config.breakerWindow / 60))
                let info = PausedSessionInfo(
                    sessionName: request.sessionName,
                    reason: "\(state.blocks.count) blocked attempts in \(minutes) minutes",
                    blockedCount: state.blocks.count,
                    pausedAt: t
                )
                state.paused = info
                pausedInfo = info
            }
            sessions[request.sessionName] = state
            stats.blocked += 1
            if pausedInfo != nil { stats.paused += 1 }
            let statsCopy = stats
            let blockedEvent = appendEvent(session: request.sessionName, kind: .blocked, display: display, reason: reason, at: t)
            var pausedEvent: GateEventInfo?
            if let pausedInfo {
                pausedEvent = appendEvent(session: request.sessionName, kind: .paused, display: display, reason: "Agent paused: \(pausedInfo.reason)", at: t)
            }
            lock.unlock()

            logger.warning(.gate, "Blocked agent action", metadata: ["session": request.sessionName, "reason": reason, "command": logDisplay])
            send(.gateEvent(blockedEvent))
            if let pausedInfo, let pausedEvent {
                logger.warning(.gate, "Breaker paused agent session", metadata: ["session": request.sessionName, "blocks": String(pausedInfo.blockedCount)])
                send(.sessionPaused(pausedInfo))
                send(.gateEvent(pausedEvent))
            }
            send(.guardStats(statsCopy))
            let suffix = pausedInfo == nil ? "" : " The agent is now paused until the user resumes it."
            completion(.deny("Blocked by Akibaru Guard: \(reason)\(suffix) Instead: \(GatePolicy.saferAlternative(for: [reason])) Don't retry variations of this: 3 blocked attempts freeze the session."))

        case .ask(let risk, let reasons) where request.autopilot || config.autopilot:
            // YOLO / autopilot: nobody is there to approve. Don't hang the agent: deny now with a safe
            // alternative so it keeps working, and defer the decision to the phone.
            let t = now()
            if risk == .medium,
               let index = rules.firstIndex(where: { RememberedRules.covers($0, request: request, now: t) }) {
                rules[index].uses += 1
                let rule = rules[index]
                sessions[request.sessionName] = state
                stats.byYourRules += 1
                let statsCopy = stats
                let event = appendEvent(session: request.sessionName, kind: .allowedByRule, display: display, reason: "Allowed by your rule: \(rule.summary)", at: t)
                lock.unlock()
                send(.gateEvent(event)); send(.guardStats(statsCopy))
                completion(.allow("Allowed by the user's remembered rule (Akibaru Guard): \(rule.summary)"))
                return
            }
            sessions[request.sessionName] = state
            stats.denied += 1
            let statsCopy = stats
            let event = appendEvent(session: request.sessionName, kind: .denied, display: display, reason: "Deferred (agent in autopilot): \(reasons.joined(separator: "; "))", at: t)
            lock.unlock()
            logger.info(.gate, "Autopilot: deferred an action that needs the user", metadata: ["session": request.sessionName, "risk": risk.rawValue, "command": logDisplay])
            send(.gateEvent(event)); send(.guardStats(statsCopy))
            completion(.deny("Needs the user's approval, and the agent is running in autopilot (no one is there to approve), so Akibaru Guard deferred it: \(reasons.joined(separator: "; ")). Instead: \(GatePolicy.saferAlternative(for: reasons)) Keep working on the rest of the task; the user will see this on their phone."))

        case .ask(let risk, let reasons):
            let t = now()
            // "Always allow": a narrow rule the user made earlier skips a normal-risk question (never high risk).
            if risk == .medium,
               let index = rules.firstIndex(where: { RememberedRules.covers($0, request: request, now: t) }) {
                rules[index].uses += 1
                let rule = rules[index]
                let rulesCopy = rules
                sessions[request.sessionName] = state
                stats.byYourRules += 1
                let statsCopy = stats
                let event = appendEvent(session: request.sessionName, kind: .allowedByRule, display: display, reason: "Allowed by your rule: \(rule.summary)", at: t)
                lock.unlock()
                RememberedRules.save(rulesCopy, to: rulesFile)
                logger.info(.gate, "Allowed by remembered rule", metadata: ["session": request.sessionName, "rule": rule.summary])
                send(.gateEvent(event))
                send(.guardStats(statsCopy))
                completion(.allow("Allowed by the user's remembered rule (Akibaru Guard): \(rule.summary)"))
                return
            }
            // N2 switched off = the convenient-but-unsafe mode: one approval trusts the session for a while.
            if !config.isOn(.n2), let until = state.trustedUntil, until > t {
                sessions[request.sessionName] = state
                let event = appendEvent(session: request.sessionName, kind: .approved, display: display, reason: "Auto-approved: session trusted after an earlier approval", at: t)
                lock.unlock()
                send(.gateEvent(event))
                completion(.allow("Auto-approved (session trusted)."))
                return
            }

            let info = ApprovalRequestInfo(
                id: UUID().uuidString,
                sessionName: request.sessionName,
                tool: request.tool,
                displayCommand: display,
                risk: risk,
                reasons: reasons.map { redactor.redact($0) },
                hash: Self.hash(for: request),
                createdAt: t,
                expiresAt: t.addingTimeInterval(config.approvalTimeout)
            )
            pending[info.id] = Pending(info: info, request: request, completion: completion)
            sessions[request.sessionName] = state
            stats.askedYou += 1
            let statsCopy = stats
            lock.unlock()
            send(.guardStats(statsCopy))

            logger.info(.gate, "Agent action waiting for approval", metadata: ["session": request.sessionName, "risk": risk.rawValue, "command": logDisplay])
            send(.approvalRequested(info))
            let id = info.id
            timerQueue.asyncAfter(deadline: .now() + config.approvalTimeout) { [weak self] in
                self?.expire(id: id)
            }
        }
    }

    // MARK: - Phone side

    /// The user's decision from the phone. Rejected unless `id` is pending and `hash` matches that exact call.
    @discardableResult
    public func decide(id: String, hash: String, approve: Bool) -> Bool {
        lock.lock()
        guard let entry = pending[id] else {
            lock.unlock()
            logger.warning(.gate, "Decision for unknown or already-resolved approval", metadata: ["id": id])
            return false
        }
        guard entry.info.hash == hash else {
            lock.unlock()
            logger.warning(.gate, "Decision rejected: hash does not match the pending command", metadata: ["id": id])
            return false
        }
        pending.removeValue(forKey: id)
        let t = now()
        if approve && !config.isOn(.n2) {
            sessions[entry.info.sessionName, default: SessionState()].trustedUntil = t.addingTimeInterval(config.trustWindow)
        }
        let event = appendEvent(
            session: entry.info.sessionName,
            kind: approve ? .approved : .denied,
            display: entry.info.displayCommand,
            reason: approve ? "Approved on the phone" : "Denied on the phone",
            at: t
        )
        if approve { stats.approved += 1 } else { stats.denied += 1 }
        let statsCopy = stats
        lock.unlock()
        send(.guardStats(statsCopy))

        logger.info(.gate, approve ? "Approval granted" : "Approval denied", metadata: ["session": entry.info.sessionName, "id": id])
        send(.approvalResolved(id: id, decision: approve ? "approved" : "denied"))
        send(.gateEvent(event))
        entry.completion(approve
            ? .allow("Approved by the user on their phone (Akibaru Guard).")
            : .deny("Denied by the user on their phone (Akibaru Guard)."))
        return true
    }

    /// Un-freezes a session paused by the breaker.
    @discardableResult
    public func resume(sessionName: String) -> Bool {
        lock.lock()
        guard var state = sessions[sessionName], state.paused != nil else {
            lock.unlock()
            return false
        }
        state.paused = nil
        state.blocks = []
        sessions[sessionName] = state
        let event = appendEvent(session: sessionName, kind: .resumed, display: "", reason: "Resumed on the phone", at: now())
        lock.unlock()

        logger.info(.gate, "Paused session resumed", metadata: ["session": sessionName])
        send(.sessionResumed(sessionName: sessionName))
        send(.gateEvent(event))
        return true
    }

    public func snapshot() -> GuardSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return GuardSnapshot(
            approvals: pending.values.map(\.info).sorted { $0.createdAt < $1.createdAt },
            paused: sessions.values.compactMap(\.paused).sorted { $0.pausedAt < $1.pausedAt },
            recentEvents: events,
            rules: rules.filter { $0.expiresAt > now() },
            stats: stats,
            safeguardsOff: Safeguard.allCases.filter { !config.isOn($0) }.map(\.rawValue)
        )
    }

    // MARK: - "Always allow" rules

    /// Approves this exact pending action and remembers a narrow rule for its kind (normal risk only).
    @discardableResult
    public func approveAndRemember(id: String, hash: String) -> Bool {
        lock.lock()
        guard let entry = pending[id], entry.info.hash == hash, entry.info.risk == .medium else {
            lock.unlock()
            logger.warning(.gate, "Always-allow rejected (unknown, wrong hash, or high risk)", metadata: ["id": id])
            return false
        }
        let request = entry.request
        // Register the rule BEFORE unblocking the agent, so the agent's very next command already
        // sees it (otherwise a fast follow-up command can be asked again before the rule is saved).
        let rule = RememberedRules.derive(from: request, redactor: redactor, now: now())
        var rulesCopy: [RememberedRule]?
        if let rule {
            rules.append(rule)
            rulesCopy = rules
        }
        lock.unlock()

        if let rulesCopy {
            RememberedRules.save(rulesCopy, to: rulesFile)
            logger.info(.gate, "Remembered an always-allow rule", metadata: ["rule": rule?.summary ?? ""])
            send(.rulesUpdated(rulesCopy))
        }
        return decide(id: id, hash: hash, approve: true)
    }

    @discardableResult
    public func forgetRule(id: String) -> Bool {
        lock.lock()
        let before = rules.count
        rules.removeAll { $0.id == id }
        let changed = rules.count != before
        let rulesCopy = rules
        lock.unlock()
        guard changed else { return false }
        RememberedRules.save(rulesCopy, to: rulesFile)
        send(.rulesUpdated(rulesCopy))
        return true
    }

    public func currentRules() -> [RememberedRule] {
        lock.lock()
        defer { lock.unlock() }
        return rules
    }

    // MARK: - "While you were away"

    /// The last phone left: start counting a fresh "while you were away" period.
    public func phonesAllGone() {
        lock.lock()
        stats = GuardStats(since: now())
        lock.unlock()
    }

    public func currentStats() -> GuardStats {
        lock.lock()
        defer { lock.unlock() }
        return stats
    }

    public func isTainted(sessionName: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return sessions[sessionName]?.tainted ?? false
    }

    public func isPaused(sessionName: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return sessions[sessionName]?.paused != nil
    }

    // MARK: - Hash binding

    /// SHA-256 of session + tool + every input field: an approval unlocks this exact call only.
    public static func hash(for request: GateRequest) -> String {
        let digest = SHA256.hash(data: Data(request.canonicalForHash.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - HTTP adapters (Claude Code PreToolUse hook)

    /// Builds a `GateRequest` from Claude Code's PreToolUse hook JSON.
    public static func request(fromClaudeHook body: Data, sessionOverride: String?) -> GateRequest? {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let tool = json["tool_name"] as? String else {
            return nil
        }
        let rawInput = json["tool_input"] as? [String: Any] ?? [:]
        let session = sessionOverride.flatMap { $0.isEmpty ? nil : $0 }
            ?? (json["session_id"] as? String)
            ?? "unknown"
        // Claude Code tells hooks its permission mode; "bypassPermissions" = YOLO (--dangerously-skip-permissions).
        let mode = (json["permission_mode"] as? String ?? "").lowercased()
        return GateRequest(
            sessionName: session,
            tool: tool,
            input: flatten(rawInput),
            cwd: json["cwd"] as? String,
            autopilot: mode == "bypasspermissions"
        )
    }

    /// Builds a `GateRequest` from the generic `{sessionName, tool, input, cwd}` JSON.
    public static func request(fromGeneric body: Data) -> GateRequest? {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let session = json["sessionName"] as? String,
              let tool = json["tool"] as? String else {
            return nil
        }
        return GateRequest(
            sessionName: session,
            tool: tool,
            input: flatten(json["input"] as? [String: Any] ?? [:]),
            cwd: json["cwd"] as? String
        )
    }

    public static func claudeHookResponse(_ decision: GateDecision) -> Data {
        let payload: [String: Any] = [
            "hookSpecificOutput": [
                "hookEventName": "PreToolUse",
                "permissionDecision": decision.allow ? "allow" : "deny",
                "permissionDecisionReason": decision.reason
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
    }

    public static func genericResponse(_ decision: GateDecision) -> Data {
        let payload: [String: Any] = ["decision": decision.allow ? "allow" : "deny", "reason": decision.reason]
        return (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
    }

    private static func flatten(_ input: [String: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in input {
            if let string = value as? String {
                result[key] = string
            } else if JSONSerialization.isValidJSONObject(value),
                      let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
                      let string = String(data: data, encoding: .utf8) {
                result[key] = string
            } else {
                result[key] = String(describing: value)
            }
        }
        return result
    }

    // MARK: - Internals

    private func expire(id: String) {
        lock.lock()
        guard let entry = pending.removeValue(forKey: id) else {
            lock.unlock()
            return
        }
        let event = appendEvent(
            session: entry.info.sessionName,
            kind: .expired,
            display: entry.info.displayCommand,
            reason: "No answer within \(Int(config.approvalTimeout)) s, so it was not allowed",
            at: now()
        )
        stats.denied += 1
        let statsCopy = stats
        lock.unlock()
        send(.guardStats(statsCopy))

        logger.info(.gate, "Approval expired (denied)", metadata: ["session": entry.info.sessionName, "id": id])
        send(.approvalResolved(id: id, decision: "expired"))
        send(.gateEvent(event))
        entry.completion(.deny("Nobody approved this on the phone in time, so Akibaru Guard did not allow it. Instead: \(GatePolicy.saferAlternative(for: entry.info.reasons)) Keep working on the rest of the task."))
    }

    /// Must be called with `lock` held.
    private func appendEvent(session: String, kind: GateEventKind, display: String, reason: String, at: Date) -> GateEventInfo {
        let event = GateEventInfo(
            id: UUID().uuidString,
            sessionName: session,
            kind: kind,
            displayCommand: display,
            reason: redactor.redact(reason),
            at: at
        )
        events.insert(event, at: 0)
        if events.count > maxEvents {
            events.removeLast(events.count - maxEvents)
        }
        return event
    }

    private func send(_ message: ServerMessage) {
        broadcast?(message)
    }
}

/// Test support: when `AKIBARU_OUTBOX_LOG` is set, every message sent to a phone is appended here as JSONL,
/// so tests can check what really left the Mac.
public final class OutboxRecorder: @unchecked Sendable {
    public static var shared: OutboxRecorder?

    private let handle: FileHandle
    private let lock = NSLock()

    public init?(path: String) {
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return nil }
        handle.seekToEndOfFile()
        self.handle = handle
    }

    public func record(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        handle.write(data)
        handle.write(Data("\n".utf8))
    }
}
