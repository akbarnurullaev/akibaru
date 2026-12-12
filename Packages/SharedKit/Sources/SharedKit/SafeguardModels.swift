import Foundation

/// Runtime security safeguard feature flags synchronized between `MacHost` and connected clients.
public struct SafeguardConfig: Codable, Equatable, Hashable, Sendable {
    public var loomClickjackingGuard: Bool
    public var terminalLinkGuard: Bool
    public var secretRedactionGuard: Bool
    public var crossSpaceGuard: Bool
    public var clipboardGuard: Bool

    public init(
        loomClickjackingGuard: Bool = true,
        terminalLinkGuard: Bool = true,
        secretRedactionGuard: Bool = true,
        crossSpaceGuard: Bool = true,
        clipboardGuard: Bool = true
    ) {
        self.loomClickjackingGuard = loomClickjackingGuard
        self.terminalLinkGuard = terminalLinkGuard
        self.secretRedactionGuard = secretRedactionGuard
        self.crossSpaceGuard = crossSpaceGuard
        self.clipboardGuard = clipboardGuard
    }

    public static let allOn = SafeguardConfig(
        loomClickjackingGuard: true,
        terminalLinkGuard: true,
        secretRedactionGuard: true,
        crossSpaceGuard: true,
        clipboardGuard: true
    )

    public static let allOff = SafeguardConfig(
        loomClickjackingGuard: false,
        terminalLinkGuard: false,
        secretRedactionGuard: false,
        crossSpaceGuard: false,
        clipboardGuard: false
    )

    public var anyEnabled: Bool {
        loomClickjackingGuard || terminalLinkGuard || secretRedactionGuard || crossSpaceGuard || clipboardGuard
    }

    private enum CodingKeys: String, CodingKey {
        case loomClickjackingGuard
        case terminalLinkGuard
        case secretRedactionGuard
        case crossSpaceGuard
        case clipboardGuard
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.loomClickjackingGuard = try container.decodeIfPresent(Bool.self, forKey: .loomClickjackingGuard) ?? true
        self.terminalLinkGuard = try container.decodeIfPresent(Bool.self, forKey: .terminalLinkGuard) ?? true
        self.secretRedactionGuard = try container.decodeIfPresent(Bool.self, forKey: .secretRedactionGuard) ?? true
        self.crossSpaceGuard = try container.decodeIfPresent(Bool.self, forKey: .crossSpaceGuard) ?? true
        self.clipboardGuard = try container.decodeIfPresent(Bool.self, forKey: .clipboardGuard) ?? true
    }
}

/// A natural-language security incident recorded when a safeguard blocks a malicious action or payload.
public struct SafeguardIncident: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let ruleId: String
    public let title: String
    public let addonId: String?
    public let addonTitle: String?
    public let attemptedSummary: String
    public let attemptedPayload: String
    public let howUserGetsHacked: String
    public let whyItHappens: String
    public let howSafeguardStoppedIt: String
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        ruleId: String,
        title: String,
        addonId: String? = nil,
        addonTitle: String? = nil,
        attemptedSummary: String,
        attemptedPayload: String,
        howUserGetsHacked: String,
        whyItHappens: String,
        howSafeguardStoppedIt: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.ruleId = ruleId
        self.title = title
        self.addonId = addonId
        self.addonTitle = addonTitle
        self.attemptedSummary = attemptedSummary
        self.attemptedPayload = attemptedPayload
        self.howUserGetsHacked = howUserGetsHacked
        self.whyItHappens = whyItHappens
        self.howSafeguardStoppedIt = howSafeguardStoppedIt
        self.timestamp = timestamp
    }
}
