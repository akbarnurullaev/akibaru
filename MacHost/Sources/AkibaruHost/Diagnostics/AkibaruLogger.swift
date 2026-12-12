import Foundation
import os

public enum LogLevel: String, Codable, Sendable, CaseIterable, Comparable {
    case debug
    case info
    case warning
    case error

    private var rank: Int {
        switch self {
        case .debug: return 0
        case .info: return 1
        case .warning: return 2
        case .error: return 3
        }
    }

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rank < rhs.rank
    }
}

public enum LogCategory: String, Codable, Sendable, CaseIterable {
    case app
    case server
    case auth
    case tmux
    case pty
    case inbox
    case apns
    case screen
    case input
    case power
    case diagnostics
}

public struct LogEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let timestamp: Date
    public let level: LogLevel
    public let category: LogCategory
    public let message: String
    public let metadata: [String: String]?

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        level: LogLevel,
        category: LogCategory,
        message: String,
        metadata: [String: String]? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
        self.metadata = metadata
    }
}

/// Unified structured logger backed by `os.Logger`, a thread-safe 500-entry ring buffer,
/// and a rotating JSONL file (`~/Library/Logs/Akibaru/machost.jsonl`, rotating at 5 MB).
public final class AkibaruLogger: @unchecked Sendable {
    public static let defaultMaxEntries = 500
    public static let defaultMaxFileSizeBytes: UInt64 = 5 * 1024 * 1024 // 5 MB

    public static let defaultLogFileURL: URL = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("Akibaru", isDirectory: true)
            .appendingPathComponent("machost.jsonl", isDirectory: false)
    }()

    public static let shared = AkibaruLogger(logFileURL: defaultLogFileURL)

    public let logFileURL: URL?
    public let maxEntries: Int
    public let maxFileSizeBytes: UInt64

    private let lock = NSLock()
    private var ringBuffer: [LogEntry] = []
    private var _redactor: (@Sendable (String) -> String)?
    private let fileQueue = DispatchQueue(label: "com.akibaru.host.logger.file", qos: .utility)

    /// Optional thread-safe string redactor invoked on every log message and metadata value before storage/output.
    public var redactor: (@Sendable (String) -> String)? {
        get { lock.withLock { _redactor } }
        set { lock.withLock { _redactor = newValue } }
    }
    private let osLoggers: [LogCategory: Logger]
    private let encoder: JSONEncoder

    public init(
        logFileURL: URL? = nil,
        maxEntries: Int = AkibaruLogger.defaultMaxEntries,
        maxFileSizeBytes: UInt64 = AkibaruLogger.defaultMaxFileSizeBytes
    ) {
        self.logFileURL = logFileURL
        self.maxEntries = max(1, maxEntries)
        self.maxFileSizeBytes = max(1024, maxFileSizeBytes)

        var loggers: [LogCategory: Logger] = [:]
        for cat in LogCategory.allCases {
            loggers[cat] = Logger(subsystem: "com.akibaru.host", category: cat.rawValue)
        }
        self.osLoggers = loggers

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        self.encoder = enc
    }

    public func log(
        _ level: LogLevel,
        _ category: LogCategory,
        _ message: String,
        metadata: [String: String]? = nil,
        timestamp: Date = Date()
    ) {
        let activeRedactor = lock.withLock { _redactor }
        let safeMessage = activeRedactor?(message) ?? message
        let safeMetadata = metadata.map { dict in
            activeRedactor.map { fn in dict.mapValues(fn) } ?? dict
        }

        let entry = LogEntry(
            timestamp: timestamp,
            level: level,
            category: category,
            message: safeMessage,
            metadata: safeMetadata
        )

        // 1. In-memory ring buffer
        lock.lock()
        ringBuffer.append(entry)
        if ringBuffer.count > maxEntries {
            ringBuffer.removeFirst(ringBuffer.count - maxEntries)
        }
        lock.unlock()

        // 2. Unified os.Logger
        if let osLogger = osLoggers[category] {
            let metaSuffix: String
            if let safeMetadata, !safeMetadata.isEmpty {
                let pairs = safeMetadata.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
                metaSuffix = " [\(pairs)]"
            } else {
                metaSuffix = ""
            }
            let full = "\(safeMessage)\(metaSuffix)"
            switch level {
            case .debug:
                osLogger.debug("\(full, privacy: .public)")
            case .info:
                osLogger.info("\(full, privacy: .public)")
            case .warning:
                osLogger.warning("\(full, privacy: .public)")
            case .error:
                osLogger.error("\(full, privacy: .public)")
            }
        }

        // 3. Rotating JSONL file append
        if let fileURL = logFileURL {
            fileQueue.async { [encoder, maxFileSizeBytes] in
                Self.appendJSONLine(entry: entry, to: fileURL, encoder: encoder, maxBytes: maxFileSizeBytes)
            }
        }
    }

    public func debug(_ category: LogCategory, _ message: String, metadata: [String: String]? = nil) {
        log(.debug, category, message, metadata: metadata)
    }

    public func info(_ category: LogCategory, _ message: String, metadata: [String: String]? = nil) {
        log(.info, category, message, metadata: metadata)
    }

    public func warning(_ category: LogCategory, _ message: String, metadata: [String: String]? = nil) {
        log(.warning, category, message, metadata: metadata)
    }

    public func error(_ category: LogCategory, _ message: String, metadata: [String: String]? = nil) {
        log(.error, category, message, metadata: metadata)
    }

    /// Returns recent structured log entries from the in-memory ring buffer (newest last, or filtered).
    public func recentEntries(limit: Int = 100, minLevel: LogLevel? = nil) -> [LogEntry] {
        lock.lock()
        let snapshot = ringBuffer
        lock.unlock()

        let filtered: [LogEntry]
        if let minLevel {
            filtered = snapshot.filter { $0.level >= minLevel }
        } else {
            filtered = snapshot
        }

        let clampedLimit = max(0, limit)
        if filtered.count <= clampedLimit {
            return filtered
        }
        return Array(filtered.suffix(clampedLimit))
    }

    /// Blocks until pending file writes complete (useful in unit tests).
    public func flush() {
        fileQueue.sync {}
    }

    /// Clears the in-memory ring buffer.
    public func clearMemory() {
        lock.lock()
        ringBuffer.removeAll()
        lock.unlock()
    }

    /// Clears both the in-memory ring buffer and truncates the JSONL log file on disk (used by demo reset).
    public func clearAll() {
        clearMemory()
        if let fileURL = logFileURL {
            fileQueue.sync {
                try? Data().write(to: fileURL, options: .atomic)
            }
        }
    }

    private static func appendJSONLine(entry: LogEntry, to url: URL, encoder: JSONEncoder, maxBytes: UInt64) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        // Rotate if file size >= maxBytes
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? UInt64,
           size >= maxBytes {
            let rotated = url.appendingPathExtension("1")
            try? fm.removeItem(at: rotated)
            try? fm.moveItem(at: url, to: rotated)
        }

        guard var data = try? encoder.encode(entry) else { return }
        data.append(0x0A) // newline

        if fm.fileExists(atPath: url.path) {
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            }
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }
}
