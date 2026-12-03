import Foundation

public enum LayoutSuggestionAction: Sendable {
    case replace
    case keep
    case remember
}

public enum LayoutCorrectionDelivery: Equatable, Sendable {
    case none
    case suggestion
    case automaticReplacement
}

extension LayoutAction {
    public func delivery(
        automaticReplacementEnabled: Bool, mode: LayoutCorrectionMode = .automatic
    ) -> LayoutCorrectionDelivery {
        guard mode != .disabled else { return .none }
        return switch self {
        case .keep: .none
        case .suggest: .suggestion
        case .replace:
            mode == .suggestionsOnly ? .suggestion : (automaticReplacementEnabled ? .automaticReplacement : .none)
        }
    }
}

public struct LayoutException: Codable, Hashable, Sendable, Identifiable {
    public let word: String
    public let language: LayoutLanguage

    public init(word: String, language: LayoutLanguage) {
        self.word = word
        self.language = language
    }

    public var id: Self { self }
}

extension LayoutDetection {
    public var exception: LayoutException {
        LayoutException(word: candidate.typed, language: typedLanguage)
    }
}
