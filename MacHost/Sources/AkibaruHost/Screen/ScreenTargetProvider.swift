import Foundation
import CoreGraphics
import ScreenCaptureKit
import SharedKit

public enum ScreenCaptureError: Error, LocalizedError, Sendable {
    case permissionDenied
    case targetNotFound(UInt32, ScreenTargetKind)
    case encoderCreationFailed(OSStatus)
    case streamFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is not granted. Enable AkibaruHost in System Settings > Privacy & Security > Screen Recording."
        case .targetNotFound(let id, let kind):
            return "Screen target \(kind.rawValue) (\(id)) is no longer available."
        case .encoderCreationFailed(let status):
            return "Failed to create VideoToolbox H.264 encoder (OSStatus: \(status))."
        case .streamFailed(let reason):
            return "Screen stream failed: \(reason)"
        }
    }
}

public struct ResolvedScreenTarget: @unchecked Sendable {
    public let filter: SCContentFilter
    public let bounds: CGRect
    public let sourceWidth: Int
    public let sourceHeight: Int
}

/// Enumerates shareable macOS displays and windows via `ScreenCaptureKit`.
public final class ScreenTargetProvider: @unchecked Sendable {
    private let logger: AkibaruLogger

    public init(logger: AkibaruLogger = .shared) {
        self.logger = logger
    }

    public static func isScreenRecordingGranted() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public static func requestScreenRecordingAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Lists all active displays and on-screen application windows.
    public func listTargets() async throws -> [ScreenTarget] {
        guard Self.isScreenRecordingGranted() else {
            logger.warning(.screen, "Screen Recording permission not granted when listing targets")
            throw ScreenCaptureError.permissionDenied
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mainDisplayID = CGMainDisplayID()

        var targets: [ScreenTarget] = []

        for (index, display) in content.displays.enumerated() {
            let isMain = display.displayID == mainDisplayID
            let name = isMain ? "Main Display" : "Display \(index + 1)"
            targets.append(.display(
                id: display.displayID,
                name: name,
                width: display.width,
                height: display.height,
                isMain: isMain
            ))
        }

        let myPID = ProcessInfo.processInfo.processIdentifier
        for window in content.windows {
            guard window.isOnScreen else { continue }
            guard let app = window.owningApplication else { continue }
            if app.processID == myPID { continue }
            let width = Int(window.frame.width.rounded())
            let height = Int(window.frame.height.rounded())
            guard width >= 100, height >= 100 else { continue }

            let appName = app.applicationName.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (window.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if appName.isEmpty && title.isEmpty { continue }

            targets.append(.window(
                id: window.windowID,
                title: title,
                appName: appName.isEmpty ? "Window" : appName,
                bundleId: app.bundleIdentifier,
                width: width,
                height: height
            ))
        }

        logger.debug(.screen, "Enumerated screen targets", metadata: [
            "displays": String(content.displays.count),
            "totalTargets": String(targets.count)
        ])
        return targets
    }

    /// Resolves a `ScreenStreamConfig` into an `SCContentFilter` and screen-space bounds.
    public func resolveTarget(for config: ScreenStreamConfig) async throws -> ResolvedScreenTarget {
        guard Self.isScreenRecordingGranted() else {
            throw ScreenCaptureError.permissionDenied
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

        switch config.targetKind {
        case .display:
            guard let display = content.displays.first(where: { $0.displayID == config.targetId }) else {
                throw ScreenCaptureError.targetNotFound(config.targetId, .display)
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let bounds = CGDisplayBounds(display.displayID)
            return ResolvedScreenTarget(
                filter: filter,
                bounds: bounds,
                sourceWidth: display.width,
                sourceHeight: display.height
            )

        case .window:
            guard let window = content.windows.first(where: { $0.windowID == config.targetId }) else {
                throw ScreenCaptureError.targetNotFound(config.targetId, .window)
            }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            return ResolvedScreenTarget(
                filter: filter,
                bounds: window.frame,
                sourceWidth: max(Int(window.frame.width.rounded()), 1),
                sourceHeight: max(Int(window.frame.height.rounded()), 1)
            )
        }
    }
}
