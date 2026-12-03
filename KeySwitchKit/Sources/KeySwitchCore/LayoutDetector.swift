public enum LayoutLanguage: String, Codable, Hashable, Sendable {
    case english
    case ukrainian

    public var alternate: Self {
        self == .english ? .ukrainian : .english
    }

    fileprivate func admits(_ word: String) -> Bool {
        let letters: Set<Character> = switch self {
        case .english: Self.englishLetters
        case .ukrainian: Self.ukrainianLetters
        }
        let spelling = word.lowercased()
        guard let first = spelling.first, let last = spelling.last,
              letters.contains(first), letters.contains(last) else { return false }

        var previousWasApostrophe = false
        for character in spelling {
            if letters.contains(character) {
                previousWasApostrophe = false
            } else if Self.apostrophes.contains(character), !previousWasApostrophe {
                previousWasApostrophe = true
            } else {
                return false
            }
        }
        return true
    }

    private static let englishLetters = Set("abcdefghijklmnopqrstuvwxyz")
    private static let ukrainianLetters = Set("абвгґдеєжзиіїйклмнопрстуфхцчшщьюя")
    fileprivate static let apostrophes: Set<Character> = ["'", "’", "ʼ"]
}

public enum SpellingValidity: Equatable, Sendable {
    case valid
    case invalid
    case unavailable
}

public protocol LayoutSpelling: Sendable {
    func validity(of word: String, in language: LayoutLanguage) -> SpellingValidity
}

public enum LayoutAction: Equatable, Sendable {
    case keep
    case suggest
    case replace

    public var score: Int {
        switch self {
        case .keep: 0
        case .suggest: 2
        case .replace: 4
        }
    }
}

public struct LayoutDetection: Equatable, Sendable {
    public let candidate: LayoutCandidate
    public let typedLanguage: LayoutLanguage
    public let action: LayoutAction
}

public struct LayoutDetector: Sendable {
    private let spelling: any LayoutSpelling
    private var contextLanguage: LayoutLanguage?
    private var consecutiveWords = 0

    public init(spelling: any LayoutSpelling) {
        self.spelling = spelling
    }

    public mutating func evaluate(_ candidate: LayoutCandidate, typedLanguage: LayoutLanguage) -> LayoutDetection {
        let alternateLanguage = typedLanguage.alternate
        let typed = validity(of: candidate.typed, in: typedLanguage)
        let alternate = validity(of: candidate.alternate, in: alternateLanguage)
        let action: LayoutAction

        switch (typed, alternate) {
        case (.invalid, .valid):
            let letterCount = candidate.alternate.count { !LayoutLanguage.apostrophes.contains($0) }
            action = letterCount >= 4 ? .replace : .suggest
        case (.valid, .valid) where consecutiveWords >= 2 && contextLanguage == alternateLanguage:
            action = .suggest
        default:
            action = .keep
        }

        if typed == .valid, alternate == .invalid {
            consecutiveWords = contextLanguage == typedLanguage ? min(2, consecutiveWords + 1) : 1
            contextLanguage = typedLanguage
        } else {
            resetContext()
        }

        return LayoutDetection(candidate: candidate, typedLanguage: typedLanguage, action: action)
    }

    public mutating func resetContext() {
        contextLanguage = nil
        consecutiveWords = 0
    }

    private func validity(of word: String, in language: LayoutLanguage) -> SpellingValidity {
        guard language.admits(word) else { return .invalid }
        return spelling.validity(of: word, in: language)
    }
}
