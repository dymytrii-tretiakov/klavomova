import ApplicationServices
import Carbon
import KeySwitchCore
@testable import KeySwitchPlatform
import Testing

@MainActor
@Test
func focusAndLayoutChangesDiscardPendingKeys() throws {
    let firstField = AXUIElementCreateApplication(1)
    let secondField = AXUIElementCreateApplication(2)
    var processor = KeyboardInputProcessor(layouts: try #require(MacKeyboardLayouts()), spelling: FixtureSpelling())

    _ = processor.process(observation(1, kVK_ANSI_G), field: firstField)
    _ = processor.process(observation(2, kVK_ANSI_H), field: secondField)
    let afterFocusChange = processor.process(observation(3, kVK_Space), field: secondField)
    #expect(afterFocusChange?.candidate.typed == "h")
    #expect(afterFocusChange?.candidate.alternate == "р")

    _ = processor.process(observation(4, kVK_ANSI_G), field: secondField)
    _ = processor.process(observation(5, kVK_ANSI_H, layout: .ukrainian), field: secondField)
    let afterLayoutChange = processor.process(observation(6, kVK_Space, layout: .ukrainian), field: secondField)
    #expect(afterLayoutChange?.candidate.typed == "р")
    #expect(afterLayoutChange?.candidate.alternate == "h")
}

@MainActor
@Test
func unverifiedContextAndMissingEventsDiscardPendingKeys() throws {
    let field = AXUIElementCreateApplication(1)
    var processor = KeyboardInputProcessor(layouts: try #require(MacKeyboardLayouts()), spelling: FixtureSpelling())

    _ = processor.process(observation(1, kVK_ANSI_G), field: field)
    _ = processor.process(observation(2, kVK_ANSI_H), field: nil)
    let afterUnverifiedField = processor.process(observation(3, kVK_Space), field: field)
    #expect(afterUnverifiedField == nil)

    _ = processor.process(observation(4, kVK_ANSI_G), field: field)
    _ = processor.process(KeyboardObservation(sequence: 5, input: .reset), field: nil)
    let afterUnsupportedSource = processor.process(observation(6, kVK_Space), field: field)
    #expect(afterUnsupportedSource == nil)

    _ = processor.process(observation(7, kVK_ANSI_G), field: field)
    _ = processor.process(observation(9, kVK_ANSI_H), field: field)
    let afterMissingEvent = processor.process(observation(10, kVK_Space), field: field)
    #expect(afterMissingEvent?.candidate.typed == "h")
}

@MainActor
@Test
func processorHandlesBackspaceBeforeSpace() throws {
    let field = AXUIElementCreateApplication(1)
    var processor = KeyboardInputProcessor(layouts: try #require(MacKeyboardLayouts()), spelling: FixtureSpelling())

    _ = processor.process(observation(1, kVK_ANSI_G), field: field)
    _ = processor.process(observation(2, kVK_ANSI_H), field: field)
    _ = processor.process(observation(3, kVK_Delete), field: field)
    let candidate = processor.process(observation(4, kVK_Space), field: field)
    #expect(candidate?.candidate.typed == "g")
    #expect(candidate?.candidate.alternate == "п")
}

private func observation(
    _ sequence: UInt64, _ keyCode: Int, layout: MacKeyboardLayout = .abc
) -> KeyboardObservation {
    KeyboardObservation(
        sequence: sequence,
        input: keyInput(keyCode, layout: layout)
    )
}

private func keyInput(_ keyCode: Int, layout: MacKeyboardLayout = .abc) -> KeyboardObservation.Input {
    .key(.init(keyCode: UInt16(keyCode), flags: [], keyboardType: 40, layout: layout, frontmostPID: 1))
}

@MainActor
@Test(arguments: [
    ContextTransition.confirmed,
    .unconfirmed,
    .unfinishedWord,
    .newField
])
func onlyAContinuousSourceSwitchPreservesContext(transition: ContextTransition) throws {
    let field = AXUIElementCreateApplication(1)
    var processor = KeyboardInputProcessor(layouts: try #require(MacKeyboardLayouts()), spelling: FixtureSpelling())
    var sequence: UInt64 = 0
    func send(_ input: KeyboardObservation.Input, field: AXUIElement?) -> LayoutDetection? {
        sequence += 1
        return processor.process(KeyboardObservation(sequence: sequence, input: input), field: field)
    }
    let prefix = [kVK_ANSI_N, kVK_ANSI_B, kVK_Space, kVK_ANSI_V, kVK_ANSI_B, kVK_Space]
    for key in prefix {
        _ = send(keyInput(key, layout: .ukrainian), field: field)
    }

    if transition == .unfinishedWord {
        _ = send(keyInput(kVK_ANSI_N, layout: .ukrainian), field: field)
    }
    _ = send(.possibleSourceShortcut, field: nil)
    if transition == .unconfirmed {
        _ = send(keyInput(kVK_Space, layout: .ukrainian), field: field)
    }
    _ = send(.sourceChanged(.abc), field: nil)

    let activeField = transition == .newField ? AXUIElementCreateApplication(2) : field
    _ = send(keyInput(kVK_ANSI_G), field: activeField)
    _ = send(keyInput(kVK_ANSI_H), field: activeField)
    let decision = send(keyInput(kVK_Space), field: activeField)
    #expect(decision?.action == (transition == .confirmed ? .suggest : .keep))
}

enum ContextTransition: Sendable {
    case confirmed
    case unconfirmed
    case unfinishedWord
    case newField
}

private struct FixtureSpelling: LayoutSpelling {
    func validity(of word: String, in language: LayoutLanguage) -> SpellingValidity {
        let words = language == .english ? ["gh"] : ["ти", "ми", "пр"]
        return words.contains(word) ? .valid : .invalid
    }
}

private extension KeyboardInputProcessor {
    mutating func process(_ observation: KeyboardObservation, field: AXUIElement?) -> LayoutDetection? {
        guard let word = takeWord(observation, field: field) else { return nil }
        return evaluate(word)
    }
}

@MainActor
@Test
func rejectedContextDoesNotLeakIntoTheArgumentAfterACommand() throws {
    let field = AXUIElementCreateApplication(1)
    var processor = KeyboardInputProcessor(layouts: try #require(MacKeyboardLayouts()), spelling: FixtureSpelling())
    var sequence: UInt64 = 0
    func send(_ input: KeyboardObservation.Input) -> KeyboardInputProcessor.Word? {
        sequence += 1
        return processor.takeWord(KeyboardObservation(sequence: sequence, input: input), field: field)
    }

    for key in [kVK_ANSI_N, kVK_ANSI_B, kVK_Space, kVK_ANSI_V, kVK_ANSI_B, kVK_Space] {
        if let word = send(keyInput(key, layout: .ukrainian)) { _ = processor.evaluate(word) }
    }

    // The editor replaced a command with a chip and the next candidate no longer matched the snapshot.
    processor.discardUnverifiedContext()
    _ = send(.sourceChanged(.abc))
    _ = send(keyInput(kVK_ANSI_G))
    _ = send(keyInput(kVK_ANSI_H))
    let argument = try #require(send(keyInput(kVK_Space)))
    #expect(processor.evaluate(argument).action == .keep)
}

@Test
func disablingAutomaticReplacementRevokesPendingWritesEvenAfterReenabling() throws {
    let permission = AutomaticReplacementPermission(enabled: false)
    #expect(permission.token == nil)
    permission.setEnabled(true)
    let pending = try #require(permission.token)
    var writes = 0
    func replace() -> Bool {
        writes += 1
        return true
    }

    permission.setEnabled(false)
    #expect(!permission.isEnabled(for: pending))
    #expect(!permission.replaceIfEnabled(for: pending, replace))
    permission.setEnabled(true)
    #expect(!permission.replaceIfEnabled(for: pending, replace))
    #expect(writes == 0)

    let current = try #require(permission.token)
    #expect(permission.replaceIfEnabled(for: current, replace))
    #expect(writes == 1)
}
