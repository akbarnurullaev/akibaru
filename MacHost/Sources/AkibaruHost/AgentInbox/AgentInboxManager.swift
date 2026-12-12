import Foundation
import SharedKit

/// Hybrid Agent Inbox monitoring PTY output (BEL, OSC 9/777, approval prompts, idle-after-activity)
/// as well as exact local hook events from `127.0.0.1:9848/hook`.
public final class AgentInboxManager: @unchecked Sendable {
    public struct SessionState: Sendable, Equatable {
        public var status: AgentStatus
        public var lastPromptSnippet: String?
        public var updatedAt: Date
        public var hasRecentActivity: Bool

        public init(
            status: AgentStatus = .idle,
            lastPromptSnippet: String? = nil,
            updatedAt: Date = Date(),
            hasRecentActivity: Bool = false
        ) {
            self.status = status
            self.lastPromptSnippet = lastPromptSnippet
            self.updatedAt = updatedAt
            self.hasRecentActivity = hasRecentActivity
        }
    }

    private let lock = NSLock()
    private var sessionStates: [String: SessionState] = [:]
    private var recentEvents: [InboxEvent] = []
    private var totalEventsEmittedCount: Int = 0
    private var idleTimers: [String: DispatchWorkItem] = [:]
    private let timerQueue = DispatchQueue(label: "com.akibaru.host.inbox.timers", qos: .utility)

    private var hookServer: HookHTTPServer?
    private let idleTimeout: TimeInterval
    private let dedupeWindow: TimeInterval
    private let maxStoredEvents: Int
    private let logger: AkibaruLogger

    /// Invoked whenever a new `InboxEvent` is emitted (e.g. to broadcast via WebSocket and trigger APNs).
    public var onInboxEvent: (@Sendable (InboxEvent) -> Void)?
    /// Akibaru Guard N3: masks keys/passwords in titles and snippets before they go anywhere.
    public var redactor = SecretRedactor(enabled: true)

    public init(
        idleTimeout: TimeInterval = 15.0,
        dedupeWindow: TimeInterval = 5.0,
        maxStoredEvents: Int = 50,
        logger: AkibaruLogger = .shared
    ) {
        self.idleTimeout = idleTimeout
        self.dedupeWindow = dedupeWindow
        self.maxStoredEvents = maxStoredEvents
        self.logger = logger
    }

    deinit {
        stopHookServer()
        cancelAllTimers()
    }

    public func startHookServer(
        port: UInt16 = UInt16(AkibaruProtocol.defaultHookPort),
        diagnostics: HookDiagnosticsProvider? = nil,
        controlAPI: HookControlAPI? = nil,
        asyncRouter: HookAsyncRouter? = nil,
        controlToken: String? = nil
    ) throws {
        guard hookServer == nil else { return }
        let server = HookHTTPServer(port: port, diagnostics: diagnostics, controlAPI: controlAPI, asyncRouter: asyncRouter, logger: logger) { [weak self] payload in
            self?.handleHookPayload(payload)
        }
        server.controlToken = controlToken
        try server.start()
        self.hookServer = server
        logger.info(.diagnostics, "Local hook & diagnostics HTTP server started", metadata: [
            "bind": "127.0.0.1",
            "port": String(port)
        ])
    }

    public func stopHookServer() {
        hookServer?.stop()
        hookServer = nil
    }

    /// Processes a raw chunk of PTY output for a session and returns any emitted `InboxEvent`.
    @discardableResult
    public func processPTYOutput(sessionName: String, data: Data, now: Date = Date()) -> InboxEvent? {
        guard !data.isEmpty else { return nil }

        if let signal = TerminalOutputAnalyzer.analyze(chunk: data) {
            switch signal {
            case .oscNotification(let title, let body):
                let status: AgentStatus = title.lowercased().contains("error") ? .error : .waitingForInput
                return emitTransition(
                    sessionName: sessionName,
                    status: status,
                    title: title,
                    snippet: body,
                    now: now
                )
            case .approvalPrompt(let snippet):
                return emitTransition(
                    sessionName: sessionName,
                    status: .waitingForInput,
                    title: "Approval Needed",
                    snippet: snippet,
                    now: now
                )
            case .bell(let snippet):
                return emitTransition(
                    sessionName: sessionName,
                    status: .waitingForInput,
                    title: "Attention Needed",
                    snippet: snippet,
                    now: now
                )
            case .errorDetected(let snippet):
                return emitTransition(
                    sessionName: sessionName,
                    status: .error,
                    title: "Agent Error",
                    snippet: snippet,
                    now: now
                )
            }
        }

        // Normal output: mark session as running with recent activity and reset idle-after-activity timer.
        lock.lock()
        var state = sessionStates[sessionName] ?? SessionState()
        state.hasRecentActivity = true
        if state.status != .waitingForInput {
            state.status = .running
        }
        state.updatedAt = now
        sessionStates[sessionName] = state
        lock.unlock()

        scheduleIdleTransition(for: sessionName)
        return nil
    }

    /// Called when the user sends input to a session so `waitingForInput` clears back to `.running`.
    public func recordUserInput(sessionName: String, now: Date = Date()) {
        lock.lock()
        var state = sessionStates[sessionName] ?? SessionState()
        state.status = .running
        state.lastPromptSnippet = nil
        state.hasRecentActivity = true
        state.updatedAt = now
        sessionStates[sessionName] = state
        lock.unlock()

        scheduleIdleTransition(for: sessionName)
    }

    /// Handles an exact JSON event from `POST /hook` on `127.0.0.1:9848`.
    @discardableResult
    public func handleHookPayload(_ payload: HookEventPayload, now: Date = Date()) -> InboxEvent {
        let status = AgentStatus(rawValue: payload.status) ?? Self.parseFlexibleStatus(payload.status)
        let title = payload.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = (title?.isEmpty == false) ? title! : "\(payload.sessionName): \(status.displayName)"
        let snippet = payload.snippet ?? ""

        return emitTransition(
            sessionName: payload.sessionName,
            status: status,
            title: resolvedTitle,
            snippet: snippet,
            now: now
        )
    }

    /// Removes state and cancels timers for a killed session.
    public func removeSession(sessionName: String) {
        lock.lock()
        sessionStates.removeValue(forKey: sessionName)
        idleTimers.removeValue(forKey: sessionName)?.cancel()
        lock.unlock()
    }

    public func state(for sessionName: String) -> SessionState? {
        lock.lock()
        defer { lock.unlock() }
        return sessionStates[sessionName]
    }

    public func allEvents() -> [InboxEvent] {
        lock.lock()
        defer { lock.unlock() }
        return recentEvents
    }

    public func allSessionStates() -> [String: SessionState] {
        lock.lock()
        defer { lock.unlock() }
        return sessionStates
    }

    public var totalEventsEmitted: Int {
        lock.lock()
        defer { lock.unlock() }
        return totalEventsEmittedCount
    }

    /// Enriches a list of `TmuxSession`s with tracked AgentInbox statuses and snippets.
    public func applyStates(to sessions: [TmuxSession]) -> [TmuxSession] {
        lock.lock()
        let snapshot = sessionStates
        lock.unlock()

        return sessions.map { session in
            var enriched = session
            if let state = snapshot[session.name] {
                enriched.status = state.status
                enriched.lastPromptSnippet = state.lastPromptSnippet
                enriched.updatedAt = max(enriched.updatedAt, state.updatedAt)
            }
            return enriched
        }
    }

    // MARK: - Internal Helpers

    @discardableResult
    private func emitTransition(
        sessionName: String,
        status: AgentStatus,
        title rawTitle: String,
        snippet rawSnippet: String,
        now: Date
    ) -> InboxEvent {
        // Akibaru Guard N3: one choke point; everything below (WS inboxUpdate, APNs body, sessionList,
        // /api/sessions, logs) only ever sees the redacted text.
        let title = redactor.redact(rawTitle)
        let snippet = redactor.redact(rawSnippet)
        let normalizedSnippet = snippet.isEmpty ? nil : snippet

        lock.lock()
        if let existing = sessionStates[sessionName],
           existing.status == status,
           existing.lastPromptSnippet == normalizedSnippet,
           dedupeWindow > 0,
           now.timeIntervalSince(existing.updatedAt) < dedupeWindow {
            lock.unlock()
            return InboxEvent(
                sessionName: sessionName,
                status: status,
                title: title,
                snippet: snippet,
                timestamp: existing.updatedAt
            )
        }

        let event = InboxEvent(
            sessionName: sessionName,
            status: status,
            title: title,
            snippet: snippet,
            timestamp: now
        )

        idleTimers.removeValue(forKey: sessionName)?.cancel()
        sessionStates[sessionName] = SessionState(
            status: status,
            lastPromptSnippet: normalizedSnippet,
            updatedAt: now,
            hasRecentActivity: false
        )
        recentEvents.insert(event, at: 0)
        totalEventsEmittedCount += 1
        if recentEvents.count > maxStoredEvents {
            recentEvents.removeLast(recentEvents.count - maxStoredEvents)
        }
        let callback = onInboxEvent
        lock.unlock()

        logger.info(.inbox, "Session status transition", metadata: [
            "session": sessionName,
            "status": status.rawValue,
            "title": title
        ])

        callback?(event)
        return event
    }

    private func scheduleIdleTransition(for sessionName: String) {
        guard idleTimeout > 0 else { return }

        lock.lock()
        idleTimers[sessionName]?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.handleIdleTimeout(for: sessionName)
        }
        idleTimers[sessionName] = workItem
        lock.unlock()

        timerQueue.asyncAfter(deadline: .now() + idleTimeout, execute: workItem)
    }

    private func handleIdleTimeout(for sessionName: String) {
        lock.lock()
        guard let current = sessionStates[sessionName],
              current.status == .running,
              current.hasRecentActivity else {
            lock.unlock()
            return
        }
        lock.unlock()

        emitTransition(
            sessionName: sessionName,
            status: .done,
            title: "Session Idle",
            snippet: "Output settled after activity",
            now: Date()
        )
    }

    private func cancelAllTimers() {
        lock.lock()
        for timer in idleTimers.values {
            timer.cancel()
        }
        idleTimers.removeAll()
        lock.unlock()
    }

    private static func parseFlexibleStatus(_ raw: String) -> AgentStatus {
        switch raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "waiting", "waiting_for_input", "waitingforinput", "approval", "input":
            return .waitingForInput
        case "done", "completed", "finished", "success":
            return .done
        case "error", "failed", "failure":
            return .error
        case "running", "active", "busy":
            return .running
        default:
            return .idle
        }
    }
}
