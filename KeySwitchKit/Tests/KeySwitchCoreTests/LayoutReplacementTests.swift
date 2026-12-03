import Foundation
@testable import KeySwitchCore
import Testing

@Test
func replacesOnlyTheWordAndRestoresTheCaretAfterTheExistingSpace() throws {
    let editor = TestLayoutEditor("🙂 GHBDSN trailing", caret: 10)
    let edit = try #require(LayoutReplacement(
        decision: decision(typed: "GHBDSN", alternate: "ПРИВІТ"),
        observedSelection: NSRange(location: 9, length: 0)
    ))

    #expect(edit.attempt(in: editor, isCurrent: { true }, canRestoreSelection: { true }) == .replaced)
    #expect(editor.content == "🙂 ПРИВІТ trailing")
    #expect(editor.selections == [NSRange(location: 3, length: 6), NSRange(location: 10, length: 0)])
    #expect(editor.textWrites == ["ПРИВІТ"])
}

@Test
func waitsForTheAlreadyObservedSpaceToAppear() throws {
    let editor = TestLayoutEditor("ghbdsn", caret: 6)
    let edit = try makeEdit()
    #expect(edit.attempt(in: editor, isCurrent: { true }, canRestoreSelection: { true }) == .waitingForSpace)
    #expect(editor.selections.isEmpty)
    #expect(editor.textWrites.isEmpty)

    editor.content = "ghbdsn "
    editor.selectedRange = NSRange(location: 7, length: 0)
    #expect(edit.attempt(in: editor, isCurrent: { true }, canRestoreSelection: { true }) == .replaced)
    #expect(editor.content == "привіт ")
}

@Test(arguments: ["?ghbdsn ", "xghbdsn ", "Ghbdsn ", "ghbdsn\n"])
func neverWritesAnUnverifiedWordOrTokenSuffix(content: String) throws {
    let caret = content.utf16.count
    let editor = TestLayoutEditor(content, caret: caret)
    let edit = try makeEdit(observedCaret: caret)

    #expect(edit.attempt(in: editor, isCurrent: { true }, canRestoreSelection: { true }) != .replaced)
    #expect(editor.content == content)
    #expect(editor.selections.isEmpty)
    #expect(editor.textWrites.isEmpty)
}

enum IneligibleEdit: Sendable {
    case focusChanged
    case cursorMoved
    case textSelected
    case unsupportedEditor
    case newKeyboardInput
}

@Test(arguments: [
    IneligibleEdit.focusChanged, .cursorMoved, .textSelected, .unsupportedEditor, .newKeyboardInput
])
func unsafeOrUnsupportedEditsLeaveTextAndSelectionAlone(reason: IneligibleEdit) throws {
    let editor = TestLayoutEditor("ghbdsn ", caret: 7)
    switch reason {
    case .focusChanged: editor.focused = false
    case .cursorMoved: editor.selectedRange = NSRange(location: 4, length: 0)
    case .textSelected: editor.selectedRange = NSRange(location: 1, length: 4)
    case .unsupportedEditor: editor.settable = false
    case .newKeyboardInput: break
    }
    let edit = try makeEdit()

    let result = edit.attempt(
        in: editor,
        isCurrent: { reason != .newKeyboardInput },
        canRestoreSelection: { reason != .newKeyboardInput }
    )
    #expect(result == .skipped)
    #expect(editor.selections.isEmpty)
    #expect(editor.textWrites.isEmpty)
}

@Test
func newInputDuringSelectionDoesNotWriteTextOrMoveTheNewCaret() throws {
    let editor = TestLayoutEditor("ghbdsn ", caret: 7)
    let edit = try makeEdit()
    var current = true
    editor.onSelect = { [weak editor] in
        current = false
        editor?.selectedRange = NSRange(location: 5, length: 0)
    }

    #expect(edit.attempt(in: editor, isCurrent: { current }, canRestoreSelection: { current }) == .skipped)
    #expect(editor.textWrites.isEmpty)
    #expect(editor.selectedRange == NSRange(location: 5, length: 0))
}

@Test(arguments: [false, true])
func rejectedOrUnconfirmedWriteRestoresOurSelection(reportSuccess: Bool) throws {
    let editor = TestLayoutEditor("ghbdsn ", caret: 7)
    editor.writeResponse = reportSuccess
    let edit = try makeEdit()

    #expect(edit.attempt(in: editor, isCurrent: { true }, canRestoreSelection: { true }) == .skipped)
    #expect(editor.content == "ghbdsn ")
    #expect(editor.selectedRange == NSRange(location: 7, length: 0))
}

@Test
func aSuggestionDoesNotAuthorizeAWrite() {
    let edit = LayoutReplacement(
        decision: LayoutDetection(
            candidate: LayoutCandidate(typed: "щл", alternate: "ok"),
            typedLanguage: .ukrainian, action: .suggest
        ),
        observedSelection: NSRange(location: 3, length: 0)
    )
    #expect(edit == nil)
}

private func makeEdit(observedCaret: Int = 6) throws -> LayoutReplacement {
    try #require(LayoutReplacement(
        decision: decision(typed: "ghbdsn", alternate: "привіт"),
        observedSelection: NSRange(location: observedCaret, length: 0)
    ))
}

private func decision(typed: String, alternate: String) -> LayoutDetection {
    LayoutDetection(
        candidate: LayoutCandidate(typed: typed, alternate: alternate),
        typedLanguage: .english,
        action: .replace
    )
}

private final class TestLayoutEditor: LayoutTextEditing {
    var content: String
    var selectedRange: NSRange
    var focused = true
    var settable = true
    var writeResponse: Bool?
    var onSelect: (() -> Void)?
    private(set) var selections: [NSRange] = []
    private(set) var textWrites: [String] = []

    init(_ content: String, caret: Int) {
        self.content = content
        selectedRange = NSRange(location: caret, length: 0)
    }

    func isFocused() -> Bool { focused }
    func selection() -> NSRange? { selectedRange }
    func supportsSelectionEditing() -> Bool { settable }

    func text(in range: NSRange) -> String? {
        guard NSMaxRange(range) <= content.utf16.count else { return nil }
        return (content as NSString).substring(with: range)
    }

    func select(_ range: NSRange) -> Bool {
        selections.append(range)
        selectedRange = range
        onSelect?()
        return true
    }

    func replaceSelection(with text: String) -> Bool {
        textWrites.append(text)
        if let writeResponse { return writeResponse }
        content = (content as NSString).replacingCharacters(in: selectedRange, with: text)
        selectedRange = NSRange(location: selectedRange.location + text.utf16.count, length: 0)
        return true
    }
}

@Test
func explicitSuggestionCanBeAppliedToItsVerifiedSnapshot() throws {
    let editor = TestLayoutEditor("щл ", caret: 3)
    let suggested = LayoutDetection(
        candidate: LayoutCandidate(typed: "щл", alternate: "ok"),
        typedLanguage: .ukrainian, action: .suggest
    )
    let edit = try #require(LayoutReplacement(
        decision: suggested, observedSelection: editor.selectedRange, trigger: .userRequested
    ))
    guard case .verified(let target) = edit.verify(in: editor) else {
        Issue.record("Expected the candidate and caret to be verified")
        return
    }

    #expect(edit.attempt(
        in: editor, matching: target, isCurrent: { true }, canRestoreSelection: { true }
    ) == .replaced)
    #expect(editor.content == "ok ")
}

@Test
func explicitlyReplacingADelayedSuggestionRejectsAMovedMatchingWord() throws {
    let editor = TestLayoutEditor("ghbdsn trailing", caret: 7)
    let edit = try #require(LayoutReplacement(
        decision: decision(typed: "ghbdsn", alternate: "привіт"),
        observedSelection: editor.selectedRange, trigger: .userRequested
    ))
    guard case .verified(let target) = edit.verify(in: editor) else {
        Issue.record("Expected the original position to be verified")
        return
    }

    editor.content = " ghbdsn trailing"
    editor.selectedRange = NSRange(location: 8, length: 0)
    #expect(edit.attempt(
        in: editor, matching: target, isCurrent: { true }, canRestoreSelection: { true }
    ) == .skipped)
    #expect(editor.selections.isEmpty)
    #expect(editor.textWrites.isEmpty)
}

@Test
func manualCorrectionKeepsTheConvertedFragmentSelected() throws {
    let editor = TestLayoutEditor("🙂 GHBD", caret: 3)
    let selected = NSRange(location: 3, length: 4)
    editor.selectedRange = selected
    let edit = try #require(LayoutExplicitEdit(range: selected, original: "GHBD", replacement: "ПРИВ"))

    #expect(edit.apply(in: editor, selection: selected, isCurrent: { true }))
    #expect(editor.content == "🙂 ПРИВ")
    #expect(editor.selectedRange == selected)
}

@Test
func explicitUndoPreservesFollowingTextAndAdjustsTheCaretForUTF16() throws {
    let editor = TestLayoutEditor("a🙂 suffix", caret: 10)
    let range = NSRange(location: 1, length: 2)
    let edit = try #require(LayoutExplicitEdit(range: range, original: "🙂", replacement: "b"))
    let caret = editor.selectedRange

    #expect(edit.apply(in: editor, selection: caret, isCurrent: { true }))
    #expect(editor.content == "ab suffix")
    #expect(editor.selectedRange == NSRange(location: 9, length: 0))
}

@Test
func manualCorrectionSkipsAChangedSelection() throws {
    let editor = TestLayoutEditor("ghbd", caret: 4)
    let range = NSRange(location: 0, length: 4)
    let edit = try #require(LayoutExplicitEdit(range: range, original: "ghbd", replacement: "прив"))

    #expect(!edit.apply(in: editor, selection: range, isCurrent: { true }))
    #expect(editor.textWrites.isEmpty)
}

@Test
func explicitUndoSkipsStaleTextAndOverlappingSelection() throws {
    let editor = TestLayoutEditor("ПРИВ!", caret: 5)
    let range = NSRange(location: 0, length: 4)
    let edit = try #require(LayoutExplicitEdit(range: range, original: "прив", replacement: "ghbd"))
    #expect(!edit.apply(in: editor, selection: editor.selectedRange, isCurrent: { true }))
    editor.content = "прив!"
    editor.selectedRange = NSRange(location: 1, length: 1)
    #expect(!edit.apply(in: editor, selection: editor.selectedRange, isCurrent: { true }))
    #expect(editor.textWrites.isEmpty)
}

@Test
func explicitUndoRestoresTheCaretIfTheHostRejectsTheWrite() throws {
    let editor = TestLayoutEditor("привіт ", caret: 7)
    editor.writeResponse = false
    let range = NSRange(location: 0, length: 6)
    let edit = try #require(LayoutExplicitEdit(range: range, original: "привіт", replacement: "ghbdsn"))
    let caret = editor.selectedRange

    #expect(!edit.apply(in: editor, selection: caret, isCurrent: { true }))
    #expect(editor.content == "привіт ")
    #expect(editor.selectedRange == caret)
}
