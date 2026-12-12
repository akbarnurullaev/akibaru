import Foundation
import CoreGraphics
import ApplicationServices
import SharedKit

/// Injects remote mouse, scroll, and keyboard events on macOS via `CGEvent` (Accessibility API).
public final class RemoteInputInjector: @unchecked Sendable {
    private let lock = NSLock()
    private var targetBounds: CGRect
    private var activeDragButton: MouseButton?
    private let logger: AkibaruLogger

    public init(
        targetBounds: CGRect = CGDisplayBounds(CGMainDisplayID()),
        logger: AkibaruLogger = .shared
    ) {
        self.targetBounds = targetBounds
        self.logger = logger
    }

    public static func isAccessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    public static func requestAccessibilityAccess() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public func updateTargetBounds(_ bounds: CGRect) {
        lock.lock()
        targetBounds = bounds
        lock.unlock()
    }

    public func currentTargetBounds() -> CGRect {
        lock.lock()
        defer { lock.unlock() }
        return targetBounds
    }

    // MARK: - Pure Coordinate Helpers (Unit-Testable)

    /// Applies relative `(dx, dy)` movement and clamps the resulting point strictly within `bounds`.
    public static func clampedRelativePoint(
        current: CGPoint,
        dx: Double,
        dy: Double,
        bounds: CGRect
    ) -> CGPoint {
        guard !bounds.isEmpty else { return current }
        let maxX = max(bounds.minX, bounds.maxX - 1)
        let maxY = max(bounds.minY, bounds.maxY - 1)
        let nextX = min(max(current.x + dx, bounds.minX), maxX)
        let nextY = min(max(current.y + dy, bounds.minY), maxY)
        return CGPoint(x: nextX, y: nextY)
    }

    /// Maps normalized coordinates `(nx, ny)` in `[0, 1]` into `bounds`.
    public static func absolutePoint(
        nx: Double,
        ny: Double,
        bounds: CGRect
    ) -> CGPoint {
        guard !bounds.isEmpty else { return .zero }
        let clampedNX = min(max(nx, 0.0), 1.0)
        let clampedNY = min(max(ny, 0.0), 1.0)
        let maxX = max(bounds.minX, bounds.maxX - 1)
        let maxY = max(bounds.minY, bounds.maxY - 1)
        let x = min(bounds.minX + clampedNX * bounds.width, maxX)
        let y = min(bounds.minY + clampedNY * bounds.height, maxY)
        return CGPoint(x: x, y: y)
    }

    public static func cgEventFlags(for modifiers: [KeyModifier]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for mod in modifiers {
            switch mod {
            case .command: flags.insert(.maskCommand)
            case .shift: flags.insert(.maskShift)
            case .option: flags.insert(.maskAlternate)
            case .control: flags.insert(.maskControl)
            }
        }
        return flags
    }

    // MARK: - Event Injection

    /// Injects a `RemoteInputEvent` via `CGEvent`. Returns `false` if Accessibility permission is not granted.
    @discardableResult
    public func inject(_ event: RemoteInputEvent) -> Bool {
        guard Self.isAccessibilityGranted() else {
            logger.warning(.input, "Accessibility permission not granted; dropping remote input")
            return false
        }

        let bounds = currentTargetBounds()
        let currentLocation = CGEvent(source: nil)?.location ?? CGPoint(x: bounds.midX, y: bounds.midY)

        switch event {
        case .mouseMove(let dx, let dy):
            let dest = Self.clampedRelativePoint(current: currentLocation, dx: dx, dy: dy, bounds: bounds)
            postMouseMove(to: dest)

        case .mouseMoveAbsolute(let nx, let ny):
            let dest = Self.absolutePoint(nx: nx, ny: ny, bounds: bounds)
            postMouseMove(to: dest)

        case .mouseClick(let button, let count):
            let clicks = max(1, count)
            for clickIndex in 1...clicks {
                postMouseButton(button: button, isDown: true, at: currentLocation, clickState: Int64(clickIndex))
                postMouseButton(button: button, isDown: false, at: currentLocation, clickState: Int64(clickIndex))
            }

        case .mouseDown(let button):
            lock.withLock { activeDragButton = button }
            postMouseButton(button: button, isDown: true, at: currentLocation, clickState: 1)

        case .mouseUp(let button):
            lock.withLock {
                if activeDragButton == button { activeDragButton = nil }
            }
            postMouseButton(button: button, isDown: false, at: currentLocation, clickState: 1)

        case .scroll(let dx, let dy):
            let wheelY = Int32(clamping: Int(dy.rounded()))
            let wheelX = Int32(clamping: Int(dx.rounded()))
            if let scrollEvent = CGEvent(
                scrollWheelEvent2Source: nil,
                units: .pixel,
                wheelCount: 2,
                wheel1: wheelY,
                wheel2: wheelX,
                wheel3: 0
            ) {
                scrollEvent.post(tap: .cghidEventTap)
            }

        case .keyPress(let keyCode, let modifiers):
            let flags = Self.cgEventFlags(for: modifiers)
            if let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(keyCode), keyDown: true),
               let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(keyCode), keyDown: false) {
                keyDown.flags = flags
                keyUp.flags = flags
                keyDown.post(tap: .cghidEventTap)
                keyUp.post(tap: .cghidEventTap)
            }

        case .textInput(let text):
            injectUnicodeText(text)
        }

        return true
    }

    private func postMouseMove(to point: CGPoint) {
        let dragBtn = lock.withLock { activeDragButton }
        let eventType: CGEventType
        let cgButton: CGMouseButton
        switch dragBtn {
        case .left:
            eventType = .leftMouseDragged
            cgButton = .left
        case .right:
            eventType = .rightMouseDragged
            cgButton = .right
        case .middle:
            eventType = .otherMouseDragged
            cgButton = .center
        case nil:
            eventType = .mouseMoved
            cgButton = .left
        }

        if let move = CGEvent(mouseEventSource: nil, mouseType: eventType, mouseCursorPosition: point, mouseButton: cgButton) {
            move.post(tap: .cghidEventTap)
        }
    }

    private func postMouseButton(button: MouseButton, isDown: Bool, at point: CGPoint, clickState: Int64) {
        let eventType: CGEventType
        let cgButton: CGMouseButton
        switch button {
        case .left:
            eventType = isDown ? .leftMouseDown : .leftMouseUp
            cgButton = .left
        case .right:
            eventType = isDown ? .rightMouseDown : .rightMouseUp
            cgButton = .right
        case .middle:
            eventType = isDown ? .otherMouseDown : .otherMouseUp
            cgButton = .center
        }

        if let ev = CGEvent(mouseEventSource: nil, mouseType: eventType, mouseCursorPosition: point, mouseButton: cgButton) {
            ev.setIntegerValueField(.mouseEventClickState, value: clickState)
            ev.post(tap: .cghidEventTap)
        }
    }

    private func injectUnicodeText(_ text: String) {
        let utf16 = Array(text.utf16)
        guard !utf16.isEmpty else { return }

        // CGEvent keyboardSetUnicodeString supports up to 20 UTF-16 code units per event reliably
        let chunkSize = 20
        var offset = 0
        while offset < utf16.count {
            let end = min(offset + chunkSize, utf16.count)
            var slice = Array(utf16[offset..<end])
            if let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
               let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
                down.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                up.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
            offset = end
        }
    }
}
