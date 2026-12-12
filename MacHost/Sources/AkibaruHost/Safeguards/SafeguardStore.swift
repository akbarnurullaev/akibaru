import Foundation
import SharedKit

/// Partial or full patch accepted by `POST /api/safeguards`.
public struct SafeguardConfigPatch: Codable, Sendable, Equatable {
    public let all: Bool?
    public let loomClickjackingGuard: Bool?
    public let terminalLinkGuard: Bool?
    public let secretRedactionGuard: Bool?
    public let crossSpaceGuard: Bool?
    public let clipboardGuard: Bool?

    public init(
        all: Bool? = nil,
        loomClickjackingGuard: Bool? = nil,
        terminalLinkGuard: Bool? = nil,
        secretRedactionGuard: Bool? = nil,
        crossSpaceGuard: Bool? = nil,
        clipboardGuard: Bool? = nil
    ) {
        self.all = all
        self.loomClickjackingGuard = loomClickjackingGuard
        self.terminalLinkGuard = terminalLinkGuard
        self.secretRedactionGuard = secretRedactionGuard
        self.crossSpaceGuard = crossSpaceGuard
        self.clipboardGuard = clipboardGuard
    }
}

/// Thread-safe runtime store for `SafeguardConfig` feature flags and recent `SafeguardIncident` reports.
public final class SafeguardStore: @unchecked Sendable {
    public static let maxIncidents = 50

    private let lock = NSLock()
    private var _config: SafeguardConfig
    private var _incidents: [SafeguardIncident] = []
    private let logger: AkibaruLogger

    public var onConfigUpdated: (@Sendable (SafeguardConfig) -> Void)?
    public var onIncidentRecorded: (@Sendable (SafeguardIncident) -> Void)?
    public var onIncidentsCleared: (@Sendable () -> Void)?

    public init(
        initialConfig: SafeguardConfig? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        logger: AkibaruLogger = .shared
    ) {
        self.logger = logger
        self._config = initialConfig ?? Self.configFromEnvironment(environment)
    }

    public static func configFromEnvironment(_ env: [String: String]) -> SafeguardConfig {
        var cfg: SafeguardConfig
        if let rawAll = env["AKIBARU_SAFEGUARDS"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           ["off", "false", "0", "no"].contains(rawAll) {
            cfg = .allOff
        } else {
            cfg = .allOn
        }

        if let rawClickjacking = env["AKIBARU_GUARD_CLICKJACKING"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if ["off", "false", "0", "no"].contains(rawClickjacking) {
                cfg.loomClickjackingGuard = false
            } else if ["on", "true", "1", "yes"].contains(rawClickjacking) {
                cfg.loomClickjackingGuard = true
            }
        }

        if let rawClipboard = env["AKIBARU_GUARD_CLIPBOARD"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if ["off", "false", "0", "no"].contains(rawClipboard) {
                cfg.clipboardGuard = false
            } else if ["on", "true", "1", "yes"].contains(rawClipboard) {
                cfg.clipboardGuard = true
            }
        }
        return cfg
    }

    public var config: SafeguardConfig {
        lock.withLock { _config }
    }

    @discardableResult
    public func updateConfig(_ newConfig: SafeguardConfig) -> SafeguardConfig {
        let callback = lock.withLock { () -> (@Sendable (SafeguardConfig) -> Void)? in
            _config = newConfig
            return onConfigUpdated
        }
        logger.info(.app, "Updated safeguard config", metadata: [
            "loomClickjackingGuard": String(newConfig.loomClickjackingGuard),
            "terminalLinkGuard": String(newConfig.terminalLinkGuard),
            "secretRedactionGuard": String(newConfig.secretRedactionGuard),
            "crossSpaceGuard": String(newConfig.crossSpaceGuard)
        ])
        callback?(newConfig)
        return newConfig
    }

    @discardableResult
    public func applyPatch(_ patch: SafeguardConfigPatch) -> SafeguardConfig {
        let updated: SafeguardConfig = lock.withLock {
            var next = patch.all.map { $0 ? SafeguardConfig.allOn : SafeguardConfig.allOff } ?? _config
            if let v = patch.loomClickjackingGuard { next.loomClickjackingGuard = v }
            if let v = patch.terminalLinkGuard { next.terminalLinkGuard = v }
            if let v = patch.secretRedactionGuard { next.secretRedactionGuard = v }
            if let v = patch.crossSpaceGuard { next.crossSpaceGuard = v }
            if let v = patch.clipboardGuard { next.clipboardGuard = v }
            _config = next
            return next
        }
        logger.info(.app, "Patched safeguard config", metadata: [
            "loomClickjackingGuard": String(updated.loomClickjackingGuard),
            "anyEnabled": String(updated.anyEnabled)
        ])
        let callback = lock.withLock { onConfigUpdated }
        callback?(updated)
        return updated
    }

    public func recordIncident(_ incident: SafeguardIncident) {
        let callback = lock.withLock { () -> (@Sendable (SafeguardIncident) -> Void)? in
            _incidents.insert(incident, at: 0)
            if _incidents.count > Self.maxIncidents {
                _incidents = Array(_incidents.prefix(Self.maxIncidents))
            }
            return onIncidentRecorded
        }
        logger.warning(.app, "Safeguard blocked threat", metadata: [
            "ruleId": incident.ruleId,
            "addonId": incident.addonId ?? "none",
            "title": incident.title
        ])
        callback?(incident)
    }

    public func listIncidents() -> [SafeguardIncident] {
        lock.withLock { _incidents }
    }

    public func clearIncidents() {
        let callback = lock.withLock { () -> (@Sendable () -> Void)? in
            _incidents.removeAll()
            return onIncidentsCleared
        }
        logger.info(.app, "Cleared safeguard incidents")
        callback?()
    }
}
