import Foundation

public enum FileUploadError: Error, LocalizedError, Sendable {
    case fileTooLarge(bytes: Int, maxBytes: Int)
    case emptyData
    case invalidDestination

    public var errorDescription: String? {
        switch self {
        case .fileTooLarge(let bytes, let maxBytes):
            let mb = String(format: "%.1f", Double(bytes) / (1024 * 1024))
            let maxMB = maxBytes / (1024 * 1024)
            return "File too large (\(mb) MB). Maximum allowed size is \(maxMB) MB."
        case .emptyData:
            return "Cannot upload an empty file."
        case .invalidDestination:
            return "Resolved upload destination is outside the allowed uploads directory."
        }
    }
}

/// Safely stores files uploaded from iPhone into `/tmp/akibaru-uploads/`,
/// sanitizes filenames against path traversal / BiDi spoofing, enforces size limits,
/// prunes files older than 24 hours, and shell-escapes paths for terminal insertion.
public final class FileUploadManager: @unchecked Sendable {
    public static let defaultDirectory = URL(fileURLWithPath: "/tmp/akibaru-uploads", isDirectory: true)
    public static let defaultMaxFileSizeBytes = 25 * 1024 * 1024 // 25 MB
    public static let defaultRetentionSeconds: TimeInterval = 24 * 60 * 60 // 24 hours

    public let uploadsDirectory: URL
    public let maxFileSizeBytes: Int
    public let retentionSeconds: TimeInterval
    private let logger: AkibaruLogger

    public init(
        uploadsDirectory: URL = FileUploadManager.defaultDirectory,
        maxFileSizeBytes: Int = FileUploadManager.defaultMaxFileSizeBytes,
        retentionSeconds: TimeInterval = FileUploadManager.defaultRetentionSeconds,
        logger: AkibaruLogger = .shared
    ) {
        self.uploadsDirectory = uploadsDirectory.standardizedFileURL
        self.maxFileSizeBytes = maxFileSizeBytes
        self.retentionSeconds = retentionSeconds
        self.logger = logger
    }

    /// Saves uploaded file data into `<uploadsDirectory>/<timestamp>_<sanitizedName>` and prunes stale files.
    public func saveUpload(fileName: String, data: Data, now: Date = Date()) throws -> URL {
        guard !data.isEmpty else {
            throw FileUploadError.emptyData
        }
        guard data.count <= maxFileSizeBytes else {
            throw FileUploadError.fileTooLarge(bytes: data.count, maxBytes: maxFileSizeBytes)
        }

        let fm = FileManager.default
        if !fm.fileExists(atPath: uploadsDirectory.path) {
            try fm.createDirectory(
                at: uploadsDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }

        let sanitized = Self.sanitizeFileName(fileName)
        let timestamp = Int(now.timeIntervalSince1970)
        let uniqueName = "\(timestamp)_\(sanitized)"
        let destination = uploadsDirectory.appendingPathComponent(uniqueName, isDirectory: false).standardizedFileURL

        // Defense-in-depth: verify destination stays strictly inside uploadsDirectory
        let basePath = uploadsDirectory.path.hasSuffix("/") ? uploadsDirectory.path : uploadsDirectory.path + "/"
        guard destination.path.hasPrefix(basePath) else {
            throw FileUploadError.invalidDestination
        }

        try data.write(to: destination, options: .atomic)
        pruneExpiredFiles(now: now)

        logger.info(.app, "Saved uploaded file", metadata: [
            "path": destination.path,
            "bytes": String(data.count)
        ])
        return destination
    }

    /// Removes files in `uploadsDirectory` whose modification date is older than `retentionSeconds`.
    public func pruneExpiredFiles(now: Date = Date()) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: uploadsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsSubdirectoryDescendants]
        ) else {
            return
        }

        let cutoff = now.addingTimeInterval(-retentionSeconds)
        for item in items {
            if let values = try? item.resourceValues(forKeys: [.contentModificationDateKey]),
               let modDate = values.contentModificationDate,
               modDate < cutoff {
                try? fm.removeItem(at: item)
            }
        }
    }

    /// Sanitizes an untrusted filename by stripping path traversal, directional controls,
    /// control characters, and unsafe filesystem characters.
    public static func sanitizeFileName(_ raw: String) -> String {
        // Take only the last path component across both POSIX and Windows separators
        let normalizedSlashes = raw.replacingOccurrences(of: "\\", with: "/")
        let lastComponent = (normalizedSlashes as NSString).lastPathComponent

        var scalars: [UnicodeScalar] = []
        for scalar in lastComponent.unicodeScalars {
            let v = scalar.value
            // Drop ASCII control chars and DEL
            if v < 0x20 || v == 0x7F { continue }
            // Drop Unicode BiDi / directional override controls (Trojan Source / filename spoofing)
            if (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v) || v == 0x200E || v == 0x200F || v == 0x061C {
                continue
            }
            // Replace path/shell-awkward chars with underscore
            if scalar == "/" || scalar == "\\" || scalar == ":" || scalar == "\0" {
                scalars.append("_")
            } else if CharacterSet.whitespaces.contains(scalar) {
                scalars.append("_")
            } else {
                scalars.append(scalar)
            }
        }

        var cleaned = String(String.UnicodeScalarView(scalars))
        // Collapse repeated dots to prevent any ".." sequences
        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: ".")
        }
        // Strip leading dots/underscores
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }

        if cleaned.count > 120 {
            let ext = (cleaned as NSString).pathExtension
            if !ext.isEmpty && ext.count <= 12 {
                let stem = String(cleaned.prefix(120 - ext.count - 1))
                cleaned = "\(stem).\(ext)"
            } else {
                cleaned = String(cleaned.prefix(120))
            }
        }

        return cleaned.isEmpty ? "upload.bin" : cleaned
    }

    /// POSIX-safe single-quoted shell escaping with a trailing space for terminal insertion.
    public static func shellEscapePath(_ path: String) -> String {
        let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)' "
    }
}
