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

    #expect(edit.attempt(in: editor, isCurrent: { true }) == .replaced)
    #expect(editor.content == "🙂 ПРИВІТ trailing")
    #expect(editor.selections == [NSRange(location: 3, length: 6), NSRange(location: 10, length: 0)])
    #expect(editor.textWrites == ["ПРИВІТ"])
}

@Test
func waitsForTheAlreadyObservedSpaceToAppear() throws {
    let editor = TestLayoutEditor("ghbdsn", caret: 6)
    let edit = try makeEdit()
    #expect(edit.attempt(in: editor, isCurrent: { true }) == .waitingForSpace)
    #expect(editor.selections.isEmpty)
    #expect(editor.textWrites.isEmpty)

    editor.content = "ghbdsn "
    editor.selectedRange = NSRange(location: 7, length: 0)
    #expect(edit.attempt(in: editor, isCurrent: { true }) == .replaced)
    #expect(editor.content == "привіт ")
}

@Test(arguments: ["?ghbdsn ", "xghbdsn ", "hgbdsn ", "gh-dsn ", "gghbdsn ", "Gghbdsn ", "ghbdsn\n"])
func neverWritesAnUnverifiedWordOrTokenSuffix(content: String) throws {
    let caret = content.utf16.count
    let editor = TestLayoutEditor(content, caret: caret)
    let edit = try makeEdit(observedCaret: caret)

    #expect(edit.attempt(in: editor, isCurrent: { true }) != .replaced)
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

    let result = edit.attempt(in: editor, isCurrent: { reason != .newKeyboardInput })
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

    #expect(edit.attempt(in: editor, isCurrent: { current }) == .skipped)
    #expect(editor.textWrites.isEmpty)
    #expect(editor.selectedRange == NSRange(location: 5, length: 0))
}

@Test
func newInputAfterSelectingTheWordStillFinishesTheReplacement() throws {
    let editor = TestLayoutEditor("ghbdsn ", caret: 7)
    let edit = try makeEdit()
    var current = true
    editor.onSelect = { current = false }

    #expect(edit.attempt(in: editor, isCurrent: { current }, waitForEditor: { current }) == .replaced)
    #expect(editor.content == "привіт ")
    #expect(editor.textWrites == ["привіт"])
    #expect(editor.selectedRange == NSRange(location: 7, length: 0))
}

@Test
func newInputAfterSelectingTheWordRestoresTheCaretWhenTheWriteIsRejected() throws {
    let editor = TestLayoutEditor("ghbdsn ", caret: 7)
    editor.writeResponse = false
    let edit = try makeEdit()
    var current = true
    editor.onSelect = { current = false }

    #expect(edit.attempt(in: editor, isCurrent: { current }, waitForEditor: { current }) == .skipped)
    #expect(editor.content == "ghbdsn ")
    #expect(editor.selectedRange == NSRange(location: 7, length: 0))
}

@Test
func newInputWhileTheSelectionIsReportedLateRestoresTheCaretWithoutWriting() throws {
    let editor = TestLayoutEditor("ghbdsn ", caret: 7)
    editor.staleReadsAfterSelect = 100
    let edit = try makeEdit()
    var current = true
    editor.onSelect = { current = false }

    #expect(edit.attempt(in: editor, isCurrent: { current }, waitForEditor: { current }) == .skipped)
    #expect(editor.textWrites.isEmpty)
    #expect(editor.selections == [NSRange(location: 0, length: 6), NSRange(location: 7, length: 0)])
    #expect(editor.selectedRange == NSRange(location: 7, length: 0))
}

@Test
func aSelectionReportedLateIsAwaitedBeforeReplacing() throws {
    let editor = TestLayoutEditor("ghbdsn ", caret: 7)
    editor.staleReadsAfterSelect = 3
    let edit = try makeEdit()
    var waits = 0

    let result = edit.attempt(in: editor, isCurrent: { true }, waitForEditor: {
        waits += 1
        return waits <= 10
    })
    #expect(result == .replaced)
    #expect(editor.content == "привіт ")
    #expect(editor.selectedRange == NSRange(location: 7, length: 0))
    // Three late reads after selecting the word, three more after moving the caret past the space.
    #expect(editor.selections == [NSRange(location: 0, length: 6), NSRange(location: 7, length: 0)])
    #expect(waits == 6)
}

@Test
func aSelectionThatNeverArrivesRestoresTheCaretWithoutWriting() throws {
    let editor = TestLayoutEditor("ghbdsn ", caret: 7)
    editor.staleReadsAfterSelect = 100
    let edit = try makeEdit()
    var waits = 0

    let result = edit.attempt(in: editor, isCurrent: { true }, waitForEditor: {
        waits += 1
        return waits <= 5
    })
    #expect(result == .skipped)
    #expect(editor.textWrites.isEmpty)
    #expect(editor.selectedRange == NSRange(location: 7, length: 0))
}

@Test(arguments: [false, true])
func textChangedUnderTheSelectionIsNeverWritten(selectionStillReportsTheWord: Bool) throws {
    let editor = TestLayoutEditor("ghbdsn ", caret: 7)
    let edit = try makeEdit()
    var current = true
    editor.onSelect = { [weak editor] in
        guard let editor else { return }
        editor.onSelect = nil
        current = false
        if selectionStillReportsTheWord {
            // The host reports the old selection although the user's key already changed the text.
            editor.content = "x "
        } else {
            editor.content = "x "
            editor.selectedRange = NSRange(location: 1, length: 0)
        }
    }

    #expect(edit.attempt(in: editor, isCurrent: { current }, waitForEditor: { current }) == .skipped)
    #expect(editor.textWrites.isEmpty)
    #expect(editor.selections == [NSRange(location: 0, length: 6)])
    #expect(editor.content == "x ")
}

@Test
func aHostThatSelectsTheInsertedTextGetsTheCaretAfterTheSpaceEvenWithNewInput() throws {
    let editor = TestLayoutEditor("ghbdsn ", caret: 7)
    editor.selectsInsertedText = true
    let edit = try makeEdit()
    var current = true
    editor.onSelect = { current = false }

    #expect(edit.attempt(in: editor, isCurrent: { current }, waitForEditor: { current }) == .replaced)
    #expect(editor.content == "привіт ")
    #expect(editor.selectedRange == NSRange(location: 7, length: 0))
}

@Test(arguments: [false, true])
func rejectedOrUnconfirmedWriteRestoresOurSelection(reportSuccess: Bool) throws {
    let editor = TestLayoutEditor("ghbdsn ", caret: 7)
    editor.writeResponse = reportSuccess
    let edit = try makeEdit()

    #expect(edit.attempt(in: editor, isCurrent: { true }) == .skipped)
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
    /// Models hosts that update the accessibility selection asynchronously: after a `select`, this many reads
    /// still return the selection from before it.
    var staleReadsAfterSelect = 0
    /// Models hosts that leave the inserted text selected after a write.
    var selectsInsertedText = false
    private(set) var selections: [NSRange] = []
    private(set) var textWrites: [String] = []
    private var staleReads = 0
    private var staleSelection: NSRange?

    init(_ content: String, caret: Int) {
        self.content = content
        selectedRange = NSRange(location: caret, length: 0)
    }

    func isFocused() -> Bool { focused }
    func supportsSelectionEditing() -> Bool { settable }

    func selection() -> NSRange? {
        if staleReads > 0, let staleSelection {
            staleReads -= 1
            return staleSelection
        }
        return selectedRange
    }

    func text(in range: NSRange) -> String? {
        guard NSMaxRange(range) <= content.utf16.count else { return nil }
        return (content as NSString).substring(with: range)
    }

    func select(_ range: NSRange) -> Bool {
        selections.append(range)
        if staleReads == 0 { staleSelection = selectedRange }
        staleReads = staleReadsAfterSelect
        selectedRange = range
        onSelect?()
        return true
    }

    func replaceSelection(with text: String) -> Bool {
        textWrites.append(text)
        if let writeResponse { return writeResponse }
        content = (content as NSString).replacingCharacters(in: selectedRange, with: text)
        let length = selectsInsertedText ? text.utf16.count : 0
        selectedRange = NSRange(location: selectedRange.location + (selectsInsertedText ? 0 : text.utf16.count), length: length)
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
        in: editor, matching: target, isCurrent: { true }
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
        in: editor, matching: target, isCurrent: { true }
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

@Test
func keepsTheCapitalLetterAHostAddedAfterTheSpace() throws {
    let editor = TestLayoutEditor("Ghbdsn ", caret: 7)
    let edit = try makeEdit()

    #expect(edit.attempt(in: editor, isCurrent: { true }) == .replaced)
    #expect(editor.content == "Привіт ")
    #expect(editor.textWrites == ["Привіт"])
}

@Test
func contextSurvivesAHostCapitalizingTheWordAfterCapture() throws {
    let editor = TestLayoutEditor("Ok. ghbdsn ", caret: 11)
    let candidate = LayoutCandidate(typed: "ghbdsn", alternate: "привіт")
    guard case .verified(let context) = LayoutCorrectionContext.capture(
        in: editor, candidate: candidate, observedSelection: NSRange(location: 11, length: 0)
    ) else {
        Issue.record("context was not captured")
        return
    }
    editor.content = "Ok. Ghbdsn "
    let edit = try makeEdit(observedCaret: 11)

    #expect(context.matchesText(in: editor))
    #expect(edit.attempt(
        in: editor, matching: context.target, isCurrent: { true }, isContextIntact: { context.matchesText(in: editor) }
    ) == .replaced)
    #expect(editor.content == "Ok. Привіт ")
}

@Test
func contextStillRejectsAChangeBeforeTheWord() throws {
    let editor = TestLayoutEditor("Ok. ghbdsn ", caret: 11)
    let candidate = LayoutCandidate(typed: "ghbdsn", alternate: "привіт")
    guard case .verified(let context) = LayoutCorrectionContext.capture(
        in: editor, candidate: candidate, observedSelection: NSRange(location: 11, length: 0)
    ) else {
        Issue.record("context was not captured")
        return
    }
    editor.content = "Ox. ghbdsn "

    #expect(!context.matchesText(in: editor))
}

@Test
func replacesAWordTheHostSpellingCorrectionRewroteOnTheSpace() throws {
    let editor = TestLayoutEditor("ok nrtcn ", caret: 9)
    let edit = try #require(LayoutReplacement(
        decision: decision(typed: "ntrcn", alternate: "текст"),
        observedSelection: NSRange(location: 9, length: 0)
    ))

    #expect(edit.attempt(in: editor, isCurrent: { true }) == .replaced)
    #expect(editor.content == "ok текст ")
}

@Test
func leavesAWordTheHostDidNotDeriveFromTheKeys() throws {
    let editor = TestLayoutEditor("ok nothing ", caret: 11)
    let edit = try #require(LayoutReplacement(
        decision: decision(typed: "ntrcn", alternate: "текст"),
        observedSelection: NSRange(location: 11, length: 0)
    ))

    #expect(edit.attempt(in: editor, isCurrent: { true }) != .replaced)
    #expect(editor.content == "ok nothing ")
}
