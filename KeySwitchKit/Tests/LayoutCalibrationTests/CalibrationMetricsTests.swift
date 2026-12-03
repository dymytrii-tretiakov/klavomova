import KeySwitchCore
@testable import LayoutCalibration
import Testing

@Test
func reportsFalseCorrectionsAndFalseSuggestionsSeparately() throws {
    var metrics = CalibrationMetrics()
    metrics.record(.init(action: .replace, alternate: "hello"), expected: "hello")
    metrics.record(.init(action: .replace, alternate: "other"), expected: nil)
    metrics.record(.init(action: .replace, alternate: "Hello"), expected: "hello")
    metrics.record(.init(action: .suggest, alternate: "ok"), expected: "ok")
    metrics.record(.init(action: .suggest, alternate: "wrong"), expected: nil)
    metrics.record(.keep, expected: "missing")
    metrics.record(.keep, expected: nil)

    #expect(metrics.tokens == 7)
    #expect(metrics.expectedCorrections == 4)
    #expect(metrics.falseAutomatic == 2)
    #expect(metrics.falseSuggestions == 1)
    #expect(metrics.precision == 1.0 / 3)
    #expect(metrics.recall == 0.25)
    #expect(metrics.assistedRecall == 0.5)
    #expect(metrics.suggestionRate == 2.0 / 7)
}

@Test
func gateRequiresAtLeastTwoHundredAndExactPrecision() {
    var metrics = CalibrationMetrics()
    for _ in 0..<199 { metrics.record(.init(action: .replace, alternate: "hello"), expected: "hello") }
    #expect(metrics.precision == 1)
    #expect(!metrics.passesNumericGate)

    metrics.record(.init(action: .replace, alternate: "wrong"), expected: nil)
    #expect(metrics.precision == 0.995)
    #expect(metrics.passesNumericGate)

    metrics.record(.init(action: .replace, alternate: "wrong"), expected: nil)
    #expect(!metrics.passesNumericGate)
}

@Test
func emptyDenominatorsRemainUndefined() {
    var metrics = CalibrationMetrics()
    #expect(metrics.suggestionRate == nil)
    metrics.record(.keep, expected: nil)
    #expect(metrics.precision == nil)
    #expect(metrics.recall == nil)
    #expect(metrics.suggestionRate == 0)
}

@Test
func combinesCountsInsteadOfAveragingDirectionalPercentages() {
    var english = CalibrationMetrics()
    english.record(.init(action: .replace, alternate: "привіт"), expected: "привіт")
    var ukrainian = CalibrationMetrics()
    for _ in 0..<3 { ukrainian.record(.init(action: .replace, alternate: "wrong"), expected: nil) }

    let combined = CalibrationMetrics.combine(english, ukrainian)
    #expect(combined.automatic == 4)
    #expect(combined.correctAutomatic == 1)
    #expect(combined.precision == 0.25)
}
