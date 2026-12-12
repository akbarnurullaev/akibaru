import Foundation
import ServiceManagement

/// Manages Launch at Login registration via `SMAppService.mainApp`.
@MainActor
public final class LaunchAtLoginManager: ObservableObject {
    @Published public private(set) var isEnabled: Bool = false
    @Published public private(set) var statusMessage: String?
    public let isBundledApp: Bool

    private let logger: AkibaruLogger

    public init(logger: AkibaruLogger = .shared) {
        self.logger = logger
        self.isBundledApp = Bundle.main.bundleURL.pathExtension.lowercased() == "app"
        refreshStatus()
    }

    public func refreshStatus() {
        guard isBundledApp else {
            isEnabled = false
            statusMessage = "Run from /Applications/AkibaruHost.app (via Scripts/build-app.sh) to enable Launch at Login."
            return
        }

        switch SMAppService.mainApp.status {
        case .enabled:
            isEnabled = true
            statusMessage = "AkibaruHost will start automatically when you log in."
        case .requiresApproval:
            isEnabled = true
            statusMessage = "Approval required in System Settings → General → Login Items."
        case .notRegistered:
            isEnabled = false
            statusMessage = nil
        case .notFound:
            isEnabled = false
            statusMessage = "App bundle not found in Applications."
        @unknown default:
            isEnabled = false
            statusMessage = nil
        }
    }

    public func setEnabled(_ enabled: Bool) {
        guard isBundledApp else {
            refreshStatus()
            return
        }

        do {
            if enabled {
                try SMAppService.mainApp.register()
                logger.info(.app, "Registered Launch at Login via SMAppService")
            } else {
                try SMAppService.mainApp.unregister()
                logger.info(.app, "Unregistered Launch at Login via SMAppService")
            }
            refreshStatus()
        } catch {
            logger.error(.app, "Failed to update Launch at Login", metadata: ["error": error.localizedDescription])
            statusMessage = "Failed: \(error.localizedDescription)"
            refreshStatus()
        }
    }
}
