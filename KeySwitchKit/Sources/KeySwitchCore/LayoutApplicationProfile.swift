public enum LayoutCorrectionMode: String, CaseIterable, Codable, Sendable {
    case automatic
    case suggestionsOnly
    case disabled
}

public struct LayoutApplicationProfile: Codable, Equatable, Identifiable, Sendable {
    public let bundleIdentifier: String
    public let name: String
    public let mode: LayoutCorrectionMode

    public var id: String { bundleIdentifier }

    public init(bundleIdentifier: String, name: String, mode: LayoutCorrectionMode) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.mode = mode
    }
}
