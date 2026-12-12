import Foundation

/// Whether a screen streaming target is a physical/virtual display or an application window.
public enum ScreenTargetKind: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case display
    case window
}

/// A shareable macOS display or window available for remote screen streaming.
public enum ScreenTarget: Codable, Equatable, Hashable, Sendable, Identifiable {
    case display(id: UInt32, name: String, width: Int, height: Int, isMain: Bool)
    case window(id: UInt32, title: String, appName: String, bundleId: String?, width: Int, height: Int)

    /// Unique identifier across both displays and windows (avoids `CGDirectDisplayID` / `CGWindowID` collisions).
    public var id: String {
        switch self {
        case .display(let id, _, _, _, _):
            return "display-\(id)"
        case .window(let id, _, _, _, _, _):
            return "window-\(id)"
        }
    }

    /// Underlying CoreGraphics display ID or window ID used in `ScreenStreamConfig`.
    public var targetId: UInt32 {
        switch self {
        case .display(let id, _, _, _, _),
             .window(let id, _, _, _, _, _):
            return id
        }
    }

    public var kind: ScreenTargetKind {
        switch self {
        case .display:
            return .display
        case .window:
            return .window
        }
    }

    public var displayTitle: String {
        switch self {
        case .display(_, let name, _, _, _):
            return name
        case .window(_, let title, let appName, _, _, _):
            return title.isEmpty ? appName : title
        }
    }

    public var width: Int {
        switch self {
        case .display(_, _, let width, _, _),
             .window(_, _, _, _, let width, _):
            return width
        }
    }

    public var height: Int {
        switch self {
        case .display(_, _, _, let height, _),
             .window(_, _, _, _, _, let height):
            return height
        }
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case id
        case name
        case title
        case appName
        case bundleId
        case width
        case height
        case isMain
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(ScreenTargetKind.self, forKey: .kind)
        let id = try container.decode(UInt32.self, forKey: .id)
        let width = try container.decode(Int.self, forKey: .width)
        let height = try container.decode(Int.self, forKey: .height)

        switch kind {
        case .display:
            let name = try container.decode(String.self, forKey: .name)
            let isMain = try container.decode(Bool.self, forKey: .isMain)
            self = .display(id: id, name: name, width: width, height: height, isMain: isMain)
        case .window:
            let title = try container.decode(String.self, forKey: .title)
            let appName = try container.decode(String.self, forKey: .appName)
            let bundleId = try container.decodeIfPresent(String.self, forKey: .bundleId)
            self = .window(id: id, title: title, appName: appName, bundleId: bundleId, width: width, height: height)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case .display(let id, let name, let width, let height, let isMain):
            try container.encode(ScreenTargetKind.display, forKey: .kind)
            try container.encode(id, forKey: .id)
            try container.encode(name, forKey: .name)
            try container.encode(width, forKey: .width)
            try container.encode(height, forKey: .height)
            try container.encode(isMain, forKey: .isMain)
        case .window(let id, let title, let appName, let bundleId, let width, let height):
            try container.encode(ScreenTargetKind.window, forKey: .kind)
            try container.encode(id, forKey: .id)
            try container.encode(title, forKey: .title)
            try container.encode(appName, forKey: .appName)
            try container.encodeIfPresent(bundleId, forKey: .bundleId)
            try container.encode(width, forKey: .width)
            try container.encode(height, forKey: .height)
        }
    }
}

/// Encoding and capture parameters requested by the client when starting a screen stream.
public struct ScreenStreamConfig: Codable, Equatable, Hashable, Sendable {
    public static let defaultMaxWidth: Int = 1280
    public static let defaultFPS: Int = 30
    public static let defaultBitrateKbps: Int = 2500

    public let targetId: UInt32
    public let targetKind: ScreenTargetKind
    public let maxWidth: Int
    public let fps: Int
    public let bitrateKbps: Int

    public init(
        targetId: UInt32,
        targetKind: ScreenTargetKind,
        maxWidth: Int = ScreenStreamConfig.defaultMaxWidth,
        fps: Int = ScreenStreamConfig.defaultFPS,
        bitrateKbps: Int = ScreenStreamConfig.defaultBitrateKbps
    ) {
        self.targetId = targetId
        self.targetKind = targetKind
        self.maxWidth = maxWidth
        self.fps = fps
        self.bitrateKbps = bitrateKbps
    }
}

/// A single H.264 encoded video frame emitted by `MacHost` and decoded by `iOSClient`.
///
/// - `avccData` MUST be 4-byte big-endian length-prefixed AVCC H.264 NAL units
///   (matching `VTCompressionSession` output and `CMSampleBuffer` input).
/// - `sps` and `pps` contain the raw H.264 parameter set NAL units (without start codes
///   or length prefixes) and MUST be populated on keyframes (`isKeyframe == true`).
public struct ScreenFramePacket: Codable, Equatable, Hashable, Sendable {
    public let targetId: UInt32
    public let timestampUs: Int64
    public let isKeyframe: Bool
    public let width: Int
    public let height: Int
    public let sps: Data?
    public let pps: Data?
    public let avccData: Data

    public init(
        targetId: UInt32,
        timestampUs: Int64,
        isKeyframe: Bool,
        width: Int,
        height: Int,
        sps: Data? = nil,
        pps: Data? = nil,
        avccData: Data
    ) {
        self.targetId = targetId
        self.timestampUs = timestampUs
        self.isKeyframe = isKeyframe
        self.width = width
        self.height = height
        self.sps = sps
        self.pps = pps
        self.avccData = avccData
    }
}

/// Mouse button for remote pointer clicks and drags.
public enum MouseButton: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case left
    case right
    case middle
}

/// Keyboard modifier flags for remote key presses.
public enum KeyModifier: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case command
    case shift
    case option
    case control
}

/// Pointer, scroll, and keyboard input events forwarded from client to macOS host.
public enum RemoteInputEvent: Codable, Equatable, Hashable, Sendable {
    case mouseMove(dx: Double, dy: Double)
    case mouseMoveAbsolute(nx: Double, ny: Double)
    case mouseClick(button: MouseButton, count: Int)
    case mouseDown(button: MouseButton)
    case mouseUp(button: MouseButton)
    case scroll(dx: Double, dy: Double)
    case keyPress(keyCode: UInt16, modifiers: [KeyModifier])
    case textInput(String)

    private enum EventType: String, Codable {
        case mouseMove
        case mouseMoveAbsolute
        case mouseClick
        case mouseDown
        case mouseUp
        case scroll
        case keyPress
        case textInput
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case dx
        case dy
        case nx
        case ny
        case button
        case count
        case keyCode
        case modifiers
        case text
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(EventType.self, forKey: .type)

        switch type {
        case .mouseMove:
            let dx = try container.decode(Double.self, forKey: .dx)
            let dy = try container.decode(Double.self, forKey: .dy)
            self = .mouseMove(dx: dx, dy: dy)
        case .mouseMoveAbsolute:
            let nx = try container.decode(Double.self, forKey: .nx)
            let ny = try container.decode(Double.self, forKey: .ny)
            self = .mouseMoveAbsolute(nx: nx, ny: ny)
        case .mouseClick:
            let button = try container.decode(MouseButton.self, forKey: .button)
            let count = try container.decode(Int.self, forKey: .count)
            self = .mouseClick(button: button, count: count)
        case .mouseDown:
            let button = try container.decode(MouseButton.self, forKey: .button)
            self = .mouseDown(button: button)
        case .mouseUp:
            let button = try container.decode(MouseButton.self, forKey: .button)
            self = .mouseUp(button: button)
        case .scroll:
            let dx = try container.decode(Double.self, forKey: .dx)
            let dy = try container.decode(Double.self, forKey: .dy)
            self = .scroll(dx: dx, dy: dy)
        case .keyPress:
            let keyCode = try container.decode(UInt16.self, forKey: .keyCode)
            let modifiers = try container.decode([KeyModifier].self, forKey: .modifiers)
            self = .keyPress(keyCode: keyCode, modifiers: modifiers)
        case .textInput:
            let text = try container.decode(String.self, forKey: .text)
            self = .textInput(text)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case .mouseMove(let dx, let dy):
            try container.encode(EventType.mouseMove, forKey: .type)
            try container.encode(dx, forKey: .dx)
            try container.encode(dy, forKey: .dy)
        case .mouseMoveAbsolute(let nx, let ny):
            try container.encode(EventType.mouseMoveAbsolute, forKey: .type)
            try container.encode(nx, forKey: .nx)
            try container.encode(ny, forKey: .ny)
        case .mouseClick(let button, let count):
            try container.encode(EventType.mouseClick, forKey: .type)
            try container.encode(button, forKey: .button)
            try container.encode(count, forKey: .count)
        case .mouseDown(let button):
            try container.encode(EventType.mouseDown, forKey: .type)
            try container.encode(button, forKey: .button)
        case .mouseUp(let button):
            try container.encode(EventType.mouseUp, forKey: .type)
            try container.encode(button, forKey: .button)
        case .scroll(let dx, let dy):
            try container.encode(EventType.scroll, forKey: .type)
            try container.encode(dx, forKey: .dx)
            try container.encode(dy, forKey: .dy)
        case .keyPress(let keyCode, let modifiers):
            try container.encode(EventType.keyPress, forKey: .type)
            try container.encode(keyCode, forKey: .keyCode)
            try container.encode(modifiers, forKey: .modifiers)
        case .textInput(let text):
            try container.encode(EventType.textInput, forKey: .type)
            try container.encode(text, forKey: .text)
        }
    }
}
