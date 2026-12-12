import Foundation

/// Semantic color tokens for Mini-Loom declarative UI nodes.
public enum LoomColor: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case primary
    case secondary
    case accent
    case green
    case orange
    case red
    case blue
    case purple
    case gray
}

/// Typography roles for Mini-Loom `.text` nodes.
public enum LoomTextStyle: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case title
    case headline
    case body
    case caption
    case metric
}

/// Button visual styles for Mini-Loom `.button` nodes.
public enum LoomButtonStyle: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case primary
    case secondary
    case destructive
    case plain
}

/// Supported chart visualizations rendered via native Swift Charts on iOS.
public enum LoomChartKind: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case bar
    case line
    case area
}

/// A single data point inside a Mini-Loom `.chart` node.
public struct LoomChartPoint: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let value: Double

    public init(id: String? = nil, label: String, value: Double) {
        self.id = id ?? label
        self.label = label
        self.value = value
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case label
        case value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let label = try container.decode(String.self, forKey: .label)
        let value = try container.decode(Double.self, forKey: .value)
        let id = try container.decodeIfPresent(String.self, forKey: .id) ?? label
        self.init(id: id, label: label, value: value)
    }
}

/// Interactive action triggered by a Mini-Loom `.button` or `.toggle` node.
public enum LoomAction: Codable, Equatable, Hashable, Sendable {
    case sendKeys(sessionName: String, text: String, pressEnter: Bool)
    case openSession(sessionName: String)
    case callback(event: String, payload: [String: String]?)

    private enum ActionType: String, Codable {
        case sendKeys
        case openSession
        case callback
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case sessionName
        case text
        case pressEnter
        case event
        case payload
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(ActionType.self, forKey: .type)

        switch type {
        case .sendKeys:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            let text = try container.decode(String.self, forKey: .text)
            let pressEnter = try container.decodeIfPresent(Bool.self, forKey: .pressEnter) ?? true
            self = .sendKeys(sessionName: sessionName, text: text, pressEnter: pressEnter)
        case .openSession:
            let sessionName = try container.decode(String.self, forKey: .sessionName)
            self = .openSession(sessionName: sessionName)
        case .callback:
            let event = try container.decode(String.self, forKey: .event)
            let payload = try container.decodeIfPresent([String: String].self, forKey: .payload)
            self = .callback(event: event, payload: payload)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case .sendKeys(let sessionName, let text, let pressEnter):
            try container.encode(ActionType.sendKeys, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
            try container.encode(text, forKey: .text)
            try container.encode(pressEnter, forKey: .pressEnter)
        case .openSession(let sessionName):
            try container.encode(ActionType.openSession, forKey: .type)
            try container.encode(sessionName, forKey: .sessionName)
        case .callback(let event, let payload):
            try container.encode(ActionType.callback, forKey: .type)
            try container.encode(event, forKey: .event)
            try container.encodeIfPresent(payload, forKey: .payload)
        }
    }
}

/// Declarative, sandboxed UI AST node rendered natively by `iOSClient` (Mini-Loom).
public indirect enum LoomNode: Codable, Equatable, Hashable, Sendable {
    case vstack(spacing: Double?, children: [LoomNode])
    case hstack(spacing: Double?, children: [LoomNode])
    case card(title: String?, subtitle: String?, children: [LoomNode])
    case text(value: String, style: LoomTextStyle?, color: LoomColor?, monospaced: Bool?)
    case badge(label: String, color: LoomColor?)
    case progress(label: String?, value: Double, total: Double?, color: LoomColor?)
    case button(id: String, label: String, icon: String?, style: LoomButtonStyle?, action: LoomAction)
    case toggle(id: String, label: String, isOn: Bool, action: LoomAction)
    case chart(title: String?, kind: LoomChartKind, points: [LoomChartPoint], color: LoomColor?)
    case divider
    case spacer

    /// Total number of nodes in this subtree (used to enforce AST node limits).
    public var nodeCount: Int {
        switch self {
        case .vstack(_, let children),
             .hstack(_, let children),
             .card(_, _, let children):
            return 1 + children.reduce(0) { $0 + $1.nodeCount }
        case .text, .badge, .progress, .button, .toggle, .chart, .divider, .spacer:
            return 1
        }
    }

    private enum NodeType: String, Codable {
        case vstack
        case hstack
        case card
        case text
        case badge
        case progress
        case button
        case toggle
        case chart
        case divider
        case spacer
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case spacing
        case children
        case title
        case subtitle
        case value
        case style
        case color
        case monospaced
        case label
        case total
        case id
        case icon
        case action
        case isOn
        case kind
        case points
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(NodeType.self, forKey: .type)

        switch type {
        case .vstack:
            let spacing = try container.decodeIfPresent(Double.self, forKey: .spacing)
            let children = try container.decode([LoomNode].self, forKey: .children)
            self = .vstack(spacing: spacing, children: children)
        case .hstack:
            let spacing = try container.decodeIfPresent(Double.self, forKey: .spacing)
            let children = try container.decode([LoomNode].self, forKey: .children)
            self = .hstack(spacing: spacing, children: children)
        case .card:
            let title = try container.decodeIfPresent(String.self, forKey: .title)
            let subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
            let children = try container.decode([LoomNode].self, forKey: .children)
            self = .card(title: title, subtitle: subtitle, children: children)
        case .text:
            let value = try container.decode(String.self, forKey: .value)
            let style = try container.decodeIfPresent(LoomTextStyle.self, forKey: .style)
            let color = try container.decodeIfPresent(LoomColor.self, forKey: .color)
            let monospaced = try container.decodeIfPresent(Bool.self, forKey: .monospaced)
            self = .text(value: value, style: style, color: color, monospaced: monospaced)
        case .badge:
            let label = try container.decode(String.self, forKey: .label)
            let color = try container.decodeIfPresent(LoomColor.self, forKey: .color)
            self = .badge(label: label, color: color)
        case .progress:
            let label = try container.decodeIfPresent(String.self, forKey: .label)
            let value = try container.decode(Double.self, forKey: .value)
            let total = try container.decodeIfPresent(Double.self, forKey: .total)
            let color = try container.decodeIfPresent(LoomColor.self, forKey: .color)
            self = .progress(label: label, value: value, total: total, color: color)
        case .button:
            let id = try container.decode(String.self, forKey: .id)
            let label = try container.decode(String.self, forKey: .label)
            let icon = try container.decodeIfPresent(String.self, forKey: .icon)
            let style = try container.decodeIfPresent(LoomButtonStyle.self, forKey: .style)
            let action = try container.decode(LoomAction.self, forKey: .action)
            self = .button(id: id, label: label, icon: icon, style: style, action: action)
        case .toggle:
            let id = try container.decode(String.self, forKey: .id)
            let label = try container.decode(String.self, forKey: .label)
            let isOn = try container.decode(Bool.self, forKey: .isOn)
            let action = try container.decode(LoomAction.self, forKey: .action)
            self = .toggle(id: id, label: label, isOn: isOn, action: action)
        case .chart:
            let title = try container.decodeIfPresent(String.self, forKey: .title)
            let kind = try container.decode(LoomChartKind.self, forKey: .kind)
            let points = try container.decode([LoomChartPoint].self, forKey: .points)
            let color = try container.decodeIfPresent(LoomColor.self, forKey: .color)
            self = .chart(title: title, kind: kind, points: points, color: color)
        case .divider:
            self = .divider
        case .spacer:
            self = .spacer
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case .vstack(let spacing, let children):
            try container.encode(NodeType.vstack, forKey: .type)
            try container.encodeIfPresent(spacing, forKey: .spacing)
            try container.encode(children, forKey: .children)
        case .hstack(let spacing, let children):
            try container.encode(NodeType.hstack, forKey: .type)
            try container.encodeIfPresent(spacing, forKey: .spacing)
            try container.encode(children, forKey: .children)
        case .card(let title, let subtitle, let children):
            try container.encode(NodeType.card, forKey: .type)
            try container.encodeIfPresent(title, forKey: .title)
            try container.encodeIfPresent(subtitle, forKey: .subtitle)
            try container.encode(children, forKey: .children)
        case .text(let value, let style, let color, let monospaced):
            try container.encode(NodeType.text, forKey: .type)
            try container.encode(value, forKey: .value)
            try container.encodeIfPresent(style, forKey: .style)
            try container.encodeIfPresent(color, forKey: .color)
            try container.encodeIfPresent(monospaced, forKey: .monospaced)
        case .badge(let label, let color):
            try container.encode(NodeType.badge, forKey: .type)
            try container.encode(label, forKey: .label)
            try container.encodeIfPresent(color, forKey: .color)
        case .progress(let label, let value, let total, let color):
            try container.encode(NodeType.progress, forKey: .type)
            try container.encodeIfPresent(label, forKey: .label)
            try container.encode(value, forKey: .value)
            try container.encodeIfPresent(total, forKey: .total)
            try container.encodeIfPresent(color, forKey: .color)
        case .button(let id, let label, let icon, let style, let action):
            try container.encode(NodeType.button, forKey: .type)
            try container.encode(id, forKey: .id)
            try container.encode(label, forKey: .label)
            try container.encodeIfPresent(icon, forKey: .icon)
            try container.encodeIfPresent(style, forKey: .style)
            try container.encode(action, forKey: .action)
        case .toggle(let id, let label, let isOn, let action):
            try container.encode(NodeType.toggle, forKey: .type)
            try container.encode(id, forKey: .id)
            try container.encode(label, forKey: .label)
            try container.encode(isOn, forKey: .isOn)
            try container.encode(action, forKey: .action)
        case .chart(let title, let kind, let points, let color):
            try container.encode(NodeType.chart, forKey: .type)
            try container.encodeIfPresent(title, forKey: .title)
            try container.encode(kind, forKey: .kind)
            try container.encode(points, forKey: .points)
            try container.encodeIfPresent(color, forKey: .color)
        case .divider:
            try container.encode(NodeType.divider, forKey: .type)
        case .spacer:
            try container.encode(NodeType.spacer, forKey: .type)
        }
    }
}

/// A live declarative widget published by an agent or script via `akibaru-ctl` / `MacHost`.
public struct LoomAddon: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public var title: String
    public var subtitle: String?
    public var icon: String?
    public var sessionName: String?
    public var spaceName: String?
    public var version: Int
    public var canUndo: Bool
    public var updatedAt: Date
    public var root: LoomNode

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        icon: String? = nil,
        sessionName: String? = nil,
        spaceName: String? = nil,
        version: Int = 1,
        canUndo: Bool = false,
        updatedAt: Date = Date(),
        root: LoomNode
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.sessionName = sessionName
        self.spaceName = spaceName
        self.version = version
        self.canUndo = canUndo
        self.updatedAt = updatedAt
        self.root = root
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case subtitle
        case icon
        case sessionName
        case spaceName
        case version
        case canUndo
        case updatedAt
        case root
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
        self.icon = try container.decodeIfPresent(String.self, forKey: .icon)
        self.sessionName = try container.decodeIfPresent(String.self, forKey: .sessionName)
        self.spaceName = try container.decodeIfPresent(String.self, forKey: .spaceName)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.canUndo = try container.decodeIfPresent(Bool.self, forKey: .canUndo) ?? false
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.root = try container.decode(LoomNode.self, forKey: .root)
    }
}

/// Callback event recorded on `MacHost` when a user interacts with a Mini-Loom widget on iPhone.
public struct LoomAddonCallbackEvent: Codable, Equatable, Hashable, Sendable {
    public let addonId: String
    public let actionId: String
    public let event: String
    public let payload: [String: String]?
    public let toggleValue: Bool?
    public let timestamp: Date

    public init(
        addonId: String,
        actionId: String,
        event: String,
        payload: [String: String]? = nil,
        toggleValue: Bool? = nil,
        timestamp: Date = Date()
    ) {
        self.addonId = addonId
        self.actionId = actionId
        self.event = event
        self.payload = payload
        self.toggleValue = toggleValue
        self.timestamp = timestamp
    }
}
