import KeySwitchCore

struct CalibrationOutcome {
    var action: LayoutAction
    var alternate: String?

    static let keep = Self(action: .keep, alternate: nil)
}

struct CalibrationMetrics {
    private(set) var tokens = 0
    private(set) var expectedCorrections = 0
    private(set) var automatic = 0
    private(set) var correctAutomatic = 0
    private(set) var suggestions = 0
    private(set) var correctSuggestions = 0

    var falseAutomatic: Int { automatic - correctAutomatic }
    var falseSuggestions: Int { suggestions - correctSuggestions }

    var precision: Double? { ratio(correctAutomatic, automatic) }
    var recall: Double? { ratio(correctAutomatic, expectedCorrections) }
    var suggestionRate: Double? { ratio(suggestions, tokens) }
    var assistedRecall: Double? { ratio(correctAutomatic + correctSuggestions, expectedCorrections) }

    var passesNumericGate: Bool {
        automatic >= 200 && falseAutomatic <= automatic / 200
    }

    mutating func record(_ outcome: CalibrationOutcome, expected: String?) {
        tokens += 1
        if expected != nil { expectedCorrections += 1 }
        let matches = expected.map { outcome.alternate?.utf16.elementsEqual($0.utf16) == true } ?? false

        switch outcome.action {
        case .keep:
            break
        case .replace:
            automatic += 1
            if matches { correctAutomatic += 1 }
        case .suggest:
            suggestions += 1
            if matches { correctSuggestions += 1 }
        }
    }

    static func combine(_ first: Self, _ second: Self) -> Self {
        Self(
            tokens: first.tokens + second.tokens,
            expectedCorrections: first.expectedCorrections + second.expectedCorrections,
            automatic: first.automatic + second.automatic,
            correctAutomatic: first.correctAutomatic + second.correctAutomatic,
            suggestions: first.suggestions + second.suggestions,
            correctSuggestions: first.correctSuggestions + second.correctSuggestions
        )
    }

    private func ratio(_ numerator: Int, _ denominator: Int) -> Double? {
        denominator == 0 ? nil : Double(numerator) / Double(denominator)
    }
}
