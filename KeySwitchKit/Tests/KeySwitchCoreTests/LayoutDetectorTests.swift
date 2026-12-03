@testable import KeySwitchCore
import Testing

@Test(arguments: [false, true])
func onlyTheSuggestDecisionShowsAPopup(automaticReplacementEnabled: Bool) {
    #expect(LayoutAction.keep.delivery(automaticReplacementEnabled: automaticReplacementEnabled) == .none)
    #expect(LayoutAction.suggest.delivery(automaticReplacementEnabled: automaticReplacementEnabled) == .suggestion)
    let obvious = LayoutAction.replace.delivery(automaticReplacementEnabled: automaticReplacementEnabled)
    #expect(obvious == (automaticReplacementEnabled ? .automaticReplacement : .none))
}

@Test(arguments: [LayoutLanguage.english, .ukrainian])
func onlyValidLongAlternativeScoresFour(typedLanguage: LayoutLanguage) {
    var detector = LayoutDetector(spelling: FixtureSpelling())
    let candidate: LayoutCandidate = switch typedLanguage {
    case .english: .init(typed: "ghbdsn", alternate: "привіт")
    case .ukrainian: .init(typed: "руддщ", alternate: "hello")
    }

    let decision = detector.evaluate(candidate, typedLanguage: typedLanguage)
    #expect(decision.candidate == candidate)
    #expect(decision.action == .replace)
    #expect(decision.action.score == 4)
}

@Test
func threeLettersAndAnApostropheScoreTwo() {
    var detector = LayoutDetector(spelling: FixtureSpelling())
    let decision = detector.evaluate(.init(typed: "v'sq", alternate: "мʼій"), typedLanguage: .english)
    #expect(decision.action == .suggest)
    #expect(decision.action.score == 2)
}

@Test
func neitherValidAndOnlyTypedValidKeepOriginal() {
    var detector = LayoutDetector(spelling: FixtureSpelling())
    let neither = detector.evaluate(.init(typed: "zzz", alternate: "яяя"), typedLanguage: .english)
    let typed = detector.evaluate(.init(typed: "hello", alternate: "руддщ"), typedLanguage: .english)
    #expect(neither.action == .keep)
    #expect(typed.action == .keep)
    #expect(neither.action.score == 0)
}

@Test
func dictionaryFailureIsNotEvidenceToReplace() {
    var detector = LayoutDetector(spelling: FixtureSpelling(unavailable: [.english]))
    let decision = detector.evaluate(.init(typed: "ghbdsn", alternate: "привіт"), typedLanguage: .english)
    #expect(decision.action == .keep)
}

@Test
func wordsInTheWrongAlphabetDoNotCountAsDictionaryEvidence() {
    var detector = LayoutDetector(spelling: AcceptingSpelling())
    let latinAlternative = detector.evaluate(.init(typed: "руддщ", alternate: "ghbdsn"), typedLanguage: .english)
    let foreignAlternative = detector.evaluate(.init(typed: "hello", alternate: "руддъ"), typedLanguage: .english)
    #expect(latinAlternative.action == .keep)
    #expect(foreignAlternative.action == .keep)

    let foreignTyped = detector.evaluate(.init(typed: "hеllo", alternate: "привіт"), typedLanguage: .english)
    #expect(foreignTyped.action == .replace)
}

@Test
func bothValidNeedTwoConsecutiveOriginalWordsInTheAlternateLanguage() {
    var detector = LayoutDetector(spelling: FixtureSpelling())
    let ambiguous = LayoutCandidate(typed: "gh", alternate: "пр")
    let ukrainian = LayoutCandidate(typed: "ти", alternate: "nb")

    #expect(detector.evaluate(ambiguous, typedLanguage: .english).action == .keep)
    _ = detector.evaluate(ukrainian, typedLanguage: .ukrainian)
    #expect(detector.evaluate(ambiguous, typedLanguage: .english).action == .keep)
    _ = detector.evaluate(ukrainian, typedLanguage: .ukrainian)
    _ = detector.evaluate(.init(typed: "ми", alternate: "vb"), typedLanguage: .ukrainian)
    #expect(detector.evaluate(ambiguous, typedLanguage: .english).action == .suggest)
    #expect(detector.evaluate(ambiguous, typedLanguage: .english).action == .keep)
}

@Test
func contextSupportingTypedLanguageOrResetContextKeepsOriginal() {
    var detector = LayoutDetector(spelling: FixtureSpelling())
    let ambiguous = LayoutCandidate(typed: "gh", alternate: "пр")
    let english = LayoutCandidate(typed: "hello", alternate: "руддщ")
    _ = detector.evaluate(english, typedLanguage: .english)
    _ = detector.evaluate(english, typedLanguage: .english)
    #expect(detector.evaluate(ambiguous, typedLanguage: .english).action == .keep)

    let ukrainian = LayoutCandidate(typed: "ти", alternate: "nb")
    _ = detector.evaluate(ukrainian, typedLanguage: .ukrainian)
    _ = detector.evaluate(ukrainian, typedLanguage: .ukrainian)
    detector.resetContext()
    #expect(detector.evaluate(ambiguous, typedLanguage: .english).action == .keep)
}

private struct FixtureSpelling: LayoutSpelling {
    var unavailable: [LayoutLanguage] = []

    func validity(of word: String, in language: LayoutLanguage) -> SpellingValidity {
        guard !unavailable.contains(language) else { return .unavailable }
        let words = language == .english ? ["hello", "gh"] : ["привіт", "ти", "ми", "пр", "мʼій"]
        return words.contains(word) ? .valid : .invalid
    }
}

private struct AcceptingSpelling: LayoutSpelling {
    func validity(of word: String, in language: LayoutLanguage) -> SpellingValidity {
        .valid
    }
}
