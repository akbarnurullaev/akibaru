import Foundation
import IOKit.pwr_mgt

/// Manages a macOS IOKit power assertion to prevent idle system sleep while AkibaruHost is active.
@MainActor
public final class KeepAwakeManager: ObservableObject {
    @Published public private(set) var isEnabled: Bool = false
    @Published public private(set) var lastError: String?

    private var assertionID: IOPMAssertionID = 0
    private let reason: String

    public init(reason: String = "AkibaruHost keeping Mac awake for remote terminal & agent sessions") {
        self.reason = reason
    }

    deinit {
        if assertionID != 0 {
            IOPMAssertionRelease(assertionID)
        }
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Bool {
        if enabled {
            return enable()
        } else {
            disable()
            return true
        }
    }

    @discardableResult
    public func enable() -> Bool {
        guard !isEnabled else { return true }
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &id
        )
        if result == kIOReturnSuccess {
            assertionID = id
            isEnabled = true
            lastError = nil
            return true
        } else {
            lastError = "Failed to create power assertion (IOReturn: \(result))"
            return false
        }
    }

    public func disable() {
        guard isEnabled, assertionID != 0 else {
            isEnabled = false
            return
        }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isEnabled = false
        lastError = nil
    }

    public func toggle() {
        setEnabled(!isEnabled)
    }
}
