import Foundation
import os

enum AkibaruLogLevel: String, CaseIterable, Identifiable, Comparable, Sendable {
    case debug
    case info
    case warning
    case error

    var id: String { rawValue }

    var label: String {
        switch self {
        case .debug: return "DEBUG"
        case .info: return "INFO"
        case .warning: return "WARN"
        case .error: return "ERROR"
        }
    }

    private var rank: Int {
        switch self {
        case .debug: return 0
        case .info: return 1
        case .warning: return 2
        case .error: return 3
        }
    }

    static func < (lhs: AkibaruLogLevel, rhs: AkibaruLogLevel) -> Bool {
        lhs.rank < rhs.rank
    }
}

enum AkibaruLogCategory: String, CaseIterable, Sendable {
    case app
    case network
    case pairing
    case pty
    case push
    case screen
}

struct AkibaruLogEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let level: AkibaruLogLevel
    let category: AkibaruLogCategory
    let message: String

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: AkibaruLogLevel,
        category: AkibaruLogCategory,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
    }

    var formattedLine: String {
        let time = Self.timeFormatter.string(from: timestamp)
        return "[\(time)] [\(level.label)] [\(category.rawValue)] \(message)"
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
}

final class AkibaruLogger: ObservableObject, @unchecked Sendable {
    static let shared = AkibaruLogger()

    static let maxEntries = 300

    @Published private(set) var entries: [AkibaruLogEntry] = []

    private let lock = NSLock()
    private var buffer: [AkibaruLogEntry] = []
    private let subsystem = "com.akibaru.ios"
    private var osLoggers: [AkibaruLogCategory: Logger] = [:]

    private init() {
        for category in AkibaruLogCategory.allCases {
            osLoggers[category] = Logger(subsystem: subsystem, category: category.rawValue)
        }
    }

    func log(
        _ level: AkibaruLogLevel,
        category: AkibaruLogCategory,
        _ message: String
    ) {
        let entry = AkibaruLogEntry(level: level, category: category, message: message)

        if let osLogger = osLoggers[category] {
            switch level {
            case .debug:
                osLogger.debug("\(message, privacy: .public)")
            case .info:
                osLogger.info("\(message, privacy: .public)")
            case .warning:
                osLogger.warning("\(message, privacy: .public)")
            case .error:
                osLogger.error("\(message, privacy: .public)")
            }
        }

        let snapshot: [AkibaruLogEntry]
        lock.lock()
        buffer.append(entry)
        if buffer.count > Self.maxEntries {
            buffer.removeFirst(buffer.count - Self.maxEntries)
        }
        snapshot = buffer
        lock.unlock()

        DispatchQueue.main.async { [weak self] in
            self?.entries = snapshot
        }
    }

    func debug(_ category: AkibaruLogCategory, _ message: String) {
        log(.debug, category: category, message)
    }

    func info(_ category: AkibaruLogCategory, _ message: String) {
        log(.info, category: category, message)
    }

    func warning(_ category: AkibaruLogCategory, _ message: String) {
        log(.warning, category: category, message)
    }

    func error(_ category: AkibaruLogCategory, _ message: String) {
        log(.error, category: category, message)
    }

    func clear() {
        lock.lock()
        buffer.removeAll()
        lock.unlock()

        DispatchQueue.main.async { [weak self] in
            self?.entries = []
        }
    }

    func exportText(minimumLevel: AkibaruLogLevel? = nil) -> String {
        lock.lock()
        let copy = buffer
        lock.unlock()

        let filtered: [AkibaruLogEntry]
        if let minimumLevel {
            filtered = copy.filter { $0.level >= minimumLevel }
        } else {
            filtered = copy
        }
        return filtered.map(\.formattedLine).joined(separator: "\n")
    }
}
