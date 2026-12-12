import Foundation
import SharedKit

public enum AddonStoreError: Error, LocalizedError, Sendable {
    case invalidAddonId(String)
    case payloadTooLarge(bytes: Int, maxBytes: Int)
    case tooManyNodes(count: Int, maxCount: Int)
    case invalidDestination
    case safeguardBlocked(SafeguardIncident)

    public var errorDescription: String? {
        switch self {
        case .invalidAddonId(let raw):
            return "Invalid addon ID '\(raw)'. Allowed characters: a-z, A-Z, 0-9, '.', '_', '-'."
        case .payloadTooLarge(let bytes, let maxBytes):
            return "Addon JSON too large (\(bytes) bytes; max \(maxBytes) bytes)."
        case .tooManyNodes(let count, let maxCount):
            return "Addon AST has \(count) nodes (max \(maxCount) nodes)."
        case .invalidDestination:
            return "Resolved addon path escaped allowed directory."
        case .safeguardBlocked(let incident):
            return "\(incident.title): \(incident.attemptedSummary)"
        }
    }
}

/// Persists Mini-Loom widgets in `~/.akibaru/addons/` with 20-version undo history,
/// strict ID sanitization, size/node safety limits, and callback event logging.
public final class AddonStore: @unchecked Sendable {
    public static let maxJSONSizeBytes = 256 * 1024 // 256 KB
    public static let maxNodeCount = 128
    public static let maxHistoryVersions = 20

    public static let defaultRootDirectory: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".akibaru", isDirectory: true)
            .appendingPathComponent("addons", isDirectory: true)
    }()

    public let rootDirectory: URL
    public let historyDirectory: URL
    public let eventsDirectory: URL

    private let lock = NSLock()
    private var activeAddons: [String: LoomAddon] = [:]
    private let logger: AkibaruLogger
    private let safeguardStore: SafeguardStore?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public var onAddonUpdated: (@Sendable (LoomAddon) -> Void)?
    public var onAddonRemoved: (@Sendable (String) -> Void)?

    public init(
        rootDirectory: URL = AddonStore.defaultRootDirectory,
        logger: AkibaruLogger = .shared,
        safeguardStore: SafeguardStore? = nil
    ) {
        self.rootDirectory = rootDirectory.standardizedFileURL
        self.historyDirectory = self.rootDirectory.appendingPathComponent("history", isDirectory: true)
        self.eventsDirectory = self.rootDirectory.appendingPathComponent("events", isDirectory: true)
        self.logger = logger
        self.safeguardStore = safeguardStore

        let enc = ProtocolCodec.makeEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = enc
        self.decoder = ProtocolCodec.makeDecoder()

        loadFromDisk()
    }

    // MARK: - Strict ID Sanitization

    /// Strictly validates and sanitizes an addon ID to `[a-zA-Z0-9._-]`, rejecting traversal or empty IDs.
    public static func sanitizeAddonId(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80 else {
            throw AddonStoreError.invalidAddonId(raw)
        }
        if trimmed == "." || trimmed == ".." || trimmed.contains("..") || trimmed.contains("/") || trimmed.contains("\\") {
            throw AddonStoreError.invalidAddonId(raw)
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw AddonStoreError.invalidAddonId(raw)
        }
        return trimmed
    }

    // MARK: - CRUD & Versioning

    public func listAddons() -> [LoomAddon] {
        lock.withLock {
            Array(activeAddons.values).sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    public func addon(id: String) -> LoomAddon? {
        guard let safeId = try? Self.sanitizeAddonId(id) else { return nil }
        return lock.withLock { activeAddons[safeId] }
    }

    /// Upserts an addon, archiving any prior active version to `history/<id>/v<N>.json` (keeping last 20).
    @discardableResult
    public func upsert(_ incoming: LoomAddon, rawByteCount: Int? = nil, now: Date = Date()) throws -> LoomAddon {
        let safeId = try Self.sanitizeAddonId(incoming.id)
        if let rawByteCount, rawByteCount > Self.maxJSONSizeBytes {
            throw AddonStoreError.payloadTooLarge(bytes: rawByteCount, maxBytes: Self.maxJSONSizeBytes)
        }
        let nodeCount = incoming.root.nodeCount
        if nodeCount > Self.maxNodeCount {
            throw AddonStoreError.tooManyNodes(count: nodeCount, maxCount: Self.maxNodeCount)
        }

        var candidate = incoming
        if let safeguardStore, safeguardStore.config.loomClickjackingGuard {
            if let incident = LoomClickjackingGuard.validate(addon: candidate, now: now) {
                safeguardStore.recordIncident(incident)
                throw AddonStoreError.safeguardBlocked(incident)
            }
        }

        if let safeguardStore, safeguardStore.config.secretRedactionGuard {
            let (redacted, incident) = SecretRedactionGuard.redactAddon(candidate, now: now)
            candidate = redacted
            if let incident {
                safeguardStore.recordIncident(incident)
            }
        }

        try ensureDirectories()

        let existing = lock.withLock { activeAddons[safeId] }
        var nextVersion = 1
        if let existing {
            try archiveVersion(existing, safeId: safeId)
            nextVersion = existing.version + 1
        }

        let hasHistory = !historySnapshotURLs(for: safeId).isEmpty
        let saved = LoomAddon(
            id: safeId,
            title: candidate.title,
            subtitle: candidate.subtitle,
            icon: candidate.icon,
            sessionName: candidate.sessionName,
            spaceName: candidate.spaceName,
            version: nextVersion,
            canUndo: hasHistory,
            updatedAt: now,
            root: candidate.root
        )

        let data = try encoder.encode(saved)
        if data.count > Self.maxJSONSizeBytes {
            throw AddonStoreError.payloadTooLarge(bytes: data.count, maxBytes: Self.maxJSONSizeBytes)
        }

        let dest = try activeFileURL(for: safeId)
        try data.write(to: dest, options: .atomic)

        let callback = lock.withLock { () -> (@Sendable (LoomAddon) -> Void)? in
            activeAddons[safeId] = saved
            return onAddonUpdated
        }

        logger.info(.app, "Upserted Mini-Loom addon", metadata: [
            "addonId": safeId,
            "version": String(saved.version),
            "nodes": String(nodeCount)
        ])
        callback?(saved)
        return saved
    }

    /// Pops the latest snapshot from `history/<id>/` and restores it as active (or removes if no history exists).
    @discardableResult
    public func undo(addonId: String) throws -> LoomAddon? {
        let safeId = try Self.sanitizeAddonId(addonId)
        let snapshots = historySnapshotURLs(for: safeId)

        guard let latest = snapshots.last else {
            _ = try remove(addonId: safeId)
            return nil
        }

        let data = try Data(contentsOf: latest)
        var restored = try decoder.decode(LoomAddon.self, from: data)
        try? FileManager.default.removeItem(at: latest)

        let remainingHistory = !historySnapshotURLs(for: safeId).isEmpty
        restored.canUndo = remainingHistory

        let restoredData = try encoder.encode(restored)
        let dest = try activeFileURL(for: safeId)
        try restoredData.write(to: dest, options: .atomic)

        let callback = lock.withLock { () -> (@Sendable (LoomAddon) -> Void)? in
            activeAddons[safeId] = restored
            return onAddonUpdated
        }

        logger.info(.app, "Undid Mini-Loom addon", metadata: [
            "addonId": safeId,
            "restoredVersion": String(restored.version)
        ])
        callback?(restored)
        return restored
    }

    /// Removes the active addon file and notifies subscribers.
    @discardableResult
    public func remove(addonId: String) throws -> Bool {
        let safeId = try Self.sanitizeAddonId(addonId)
        let dest = try activeFileURL(for: safeId)
        let existed = FileManager.default.fileExists(atPath: dest.path) || lock.withLock { activeAddons[safeId] != nil }

        try? FileManager.default.removeItem(at: dest)

        let callback = lock.withLock { () -> (@Sendable (String) -> Void)? in
            activeAddons.removeValue(forKey: safeId)
            return onAddonRemoved
        }

        if existed {
            logger.info(.app, "Removed Mini-Loom addon", metadata: ["addonId": safeId])
            callback?(safeId)
        }
        return existed
    }

    /// Updates a matching `.toggle` node's `isOn` state in-place without bumping undo history.
    @discardableResult
    public func applyToggleUpdate(addonId: String, actionId: String, isOn: Bool) -> LoomAddon? {
        guard let safeId = try? Self.sanitizeAddonId(addonId) else { return nil }
        guard var current = lock.withLock({ activeAddons[safeId] }) else { return nil }

        let (updatedRoot, changed) = Self.updateToggleNode(current.root, targetId: actionId, isOn: isOn)
        guard changed else { return current }

        current.root = updatedRoot
        current.updatedAt = Date()

        if let dest = try? activeFileURL(for: safeId),
           let data = try? encoder.encode(current) {
            try? data.write(to: dest, options: .atomic)
        }

        let callback = lock.withLock { () -> (@Sendable (LoomAddon) -> Void)? in
            activeAddons[safeId] = current
            return onAddonUpdated
        }
        callback?(current)
        return current
    }

    // MARK: - Callback Events

    public func recordCallbackEvent(_ event: LoomAddonCallbackEvent) {
        guard let safeId = try? Self.sanitizeAddonId(event.addonId) else { return }
        try? ensureDirectories()

        let fileURL = eventsDirectory.appendingPathComponent("\(safeId).jsonl", isDirectory: false).standardizedFileURL
        let basePath = eventsDirectory.path.hasSuffix("/") ? eventsDirectory.path : eventsDirectory.path + "/"
        guard fileURL.path.hasPrefix(basePath) else { return }

        let lineEncoder = ProtocolCodec.makeEncoder()
        lineEncoder.outputFormatting = [.sortedKeys]
        guard var data = try? lineEncoder.encode(event) else { return }
        data.append(0x0A)

        lock.withLock {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                if let handle = try? FileHandle(forWritingTo: fileURL) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                }
            } else {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    public func recentEvents(addonId: String, limit: Int = 50) -> [LoomAddonCallbackEvent] {
        guard let safeId = try? Self.sanitizeAddonId(addonId) else { return [] }
        let fileURL = eventsDirectory.appendingPathComponent("\(safeId).jsonl", isDirectory: false).standardizedFileURL
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }

        let lines = content.split(separator: "\n")
        let slice = lines.suffix(max(1, limit))
        return slice.compactMap { line in
            try? decoder.decode(LoomAddonCallbackEvent.self, from: Data(line.utf8))
        }
    }

    public func clearEvents(addonId: String) {
        guard let safeId = try? Self.sanitizeAddonId(addonId) else { return }
        let fileURL = eventsDirectory.appendingPathComponent("\(safeId).jsonl", isDirectory: false).standardizedFileURL
        let basePath = eventsDirectory.path.hasSuffix("/") ? eventsDirectory.path : eventsDirectory.path + "/"
        guard fileURL.path.hasPrefix(basePath) else { return }
        lock.withLock {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    // MARK: - Demo Widget

    public static func makeDemoAddon(sessionName: String? = nil) -> LoomAddon {
        let targetSession = sessionName ?? "codex-1"
        return LoomAddon(
            id: "akibaru-demo-monitor",
            title: "Build & Test Monitor",
            subtitle: "Mini-Loom Live Demo",
            icon: "chart.bar.xaxis",
            sessionName: targetSession,
            spaceName: "akibaru",
            root: .vstack(spacing: 12, children: [
                .hstack(spacing: 10, children: [
                    .text(value: "98.4%", style: .metric, color: .green, monospaced: false),
                    .spacer,
                    .badge(label: "Passing", color: .green)
                ]),
                .progress(label: "Test Suite (20 / 20)", value: 20, total: 20, color: .blue),
                .chart(
                    title: "Build Duration (s)",
                    kind: .bar,
                    points: [
                        LoomChartPoint(label: "Mon", value: 4.2),
                        LoomChartPoint(label: "Tue", value: 3.8),
                        LoomChartPoint(label: "Wed", value: 3.1),
                        LoomChartPoint(label: "Thu", value: 2.9),
                        LoomChartPoint(label: "Now", value: 2.4)
                    ],
                    color: .blue
                ),
                .toggle(
                    id: "auto-deploy",
                    label: "Auto-run tests on push",
                    isOn: true,
                    action: .callback(event: "toggle_auto_deploy", payload: ["source": "demo"])
                ),
                .hstack(spacing: 8, children: [
                    .button(
                        id: "run-tests",
                        label: "Run Tests",
                        icon: "play.fill",
                        style: .primary,
                        action: .sendKeys(sessionName: targetSession, text: "swift test", pressEnter: true)
                    ),
                    .button(
                        id: "open-term",
                        label: "Open Session",
                        icon: "terminal",
                        style: .secondary,
                        action: .openSession(sessionName: targetSession)
                    )
                ])
            ])
        )
    }

    // MARK: - Internal Helpers

    private func loadFromDisk() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsSubdirectoryDescendants]
        ) else {
            return
        }

        var loaded: [String: LoomAddon] = [:]
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  var addon = try? decoder.decode(LoomAddon.self, from: data),
                  let safeId = try? Self.sanitizeAddonId(addon.id) else {
                continue
            }
            addon.canUndo = !historySnapshotURLs(for: safeId).isEmpty
            loaded[safeId] = addon
        }
        lock.withLock {
            activeAddons = loaded
        }
    }

    private func ensureDirectories() throws {
        let fm = FileManager.default
        for dir in [rootDirectory, historyDirectory, eventsDirectory] {
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
        }
    }

    private func activeFileURL(for safeId: String) throws -> URL {
        let url = rootDirectory.appendingPathComponent("\(safeId).json", isDirectory: false).standardizedFileURL
        let basePath = rootDirectory.path.hasSuffix("/") ? rootDirectory.path : rootDirectory.path + "/"
        guard url.path.hasPrefix(basePath) else {
            throw AddonStoreError.invalidDestination
        }
        return url
    }

    private func archiveVersion(_ addon: LoomAddon, safeId: String) throws {
        let dir = historyDirectory.appendingPathComponent(safeId, isDirectory: true).standardizedFileURL
        let basePath = historyDirectory.path.hasSuffix("/") ? historyDirectory.path : historyDirectory.path + "/"
        guard dir.path.hasPrefix(basePath) else {
            throw AddonStoreError.invalidDestination
        }

        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let snapshotURL = dir.appendingPathComponent("v\(addon.version).json", isDirectory: false)
        let data = try encoder.encode(addon)
        try data.write(to: snapshotURL, options: .atomic)

        // Keep only the last maxHistoryVersions snapshots
        let all = historySnapshotURLs(for: safeId)
        if all.count > Self.maxHistoryVersions {
            let toDelete = all.prefix(all.count - Self.maxHistoryVersions)
            for old in toDelete {
                try? fm.removeItem(at: old)
            }
        }
    }

    private func historySnapshotURLs(for safeId: String) -> [URL] {
        let dir = historyDirectory.appendingPathComponent(safeId, isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return files
            .filter { $0.pathExtension == "json" && $0.lastPathComponent.hasPrefix("v") }
            .sorted { lhs, rhs in
                let lNum = Int(lhs.deletingPathExtension().lastPathComponent.dropFirst()) ?? 0
                let rNum = Int(rhs.deletingPathExtension().lastPathComponent.dropFirst()) ?? 0
                return lNum < rNum
            }
    }

    private static func updateToggleNode(_ node: LoomNode, targetId: String, isOn: Bool) -> (LoomNode, Bool) {
        switch node {
        case .toggle(let id, let label, _, let action) where id == targetId:
            return (.toggle(id: id, label: label, isOn: isOn, action: action), true)

        case .vstack(let spacing, let children):
            var changed = false
            let mapped = children.map { child -> LoomNode in
                let (updated, didChange) = updateToggleNode(child, targetId: targetId, isOn: isOn)
                if didChange { changed = true }
                return updated
            }
            return (.vstack(spacing: spacing, children: mapped), changed)

        case .hstack(let spacing, let children):
            var changed = false
            let mapped = children.map { child -> LoomNode in
                let (updated, didChange) = updateToggleNode(child, targetId: targetId, isOn: isOn)
                if didChange { changed = true }
                return updated
            }
            return (.hstack(spacing: spacing, children: mapped), changed)

        case .card(let title, let subtitle, let children):
            var changed = false
            let mapped = children.map { child -> LoomNode in
                let (updated, didChange) = updateToggleNode(child, targetId: targetId, isOn: isOn)
                if didChange { changed = true }
                return updated
            }
            return (.card(title: title, subtitle: subtitle, children: mapped), changed)

        default:
            return (node, false)
        }
    }
}
