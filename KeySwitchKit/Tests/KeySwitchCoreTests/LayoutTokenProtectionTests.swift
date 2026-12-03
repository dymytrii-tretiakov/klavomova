import Foundation
@testable import KeySwitchCore
import Testing

@Test(arguments: [
    "/", "/re", "/custom-command_1", "/кастомна-команда", "/custom:tool", "(/partial", "text /review"
])
func slashProtectionDoesNotRequireAKnownOrCompletedCommand(prefix: String) {
    #expect(LayoutTokenKind.atEnd(of: prefix) == .slashCommand)
}

@Test(arguments: ["@name", "@", "@{tool}", "@{Jane Doe", "mail@example.org", "@\"Jane Doe"])
func protectsMentionsAndEmails(prefix: String) {
    #expect(LayoutTokenKind.atEnd(of: prefix) == .mention)
}

@Test(arguments: ["--", "-x", "--dry-run", "--description=\"plain phrase", "'--unknown flag"])
func protectsFlagsAndTheirQuotedValues(prefix: String) {
    #expect(LayoutTokenKind.atEnd(of: prefix) == .flag)
}

@Test(arguments: [
    "src/\"my file", "src/main.swift", "./draft", "../draft", "~/Documents/report", "/tmp/file", "C:\\Users\\Ada",
    "\\\\server\\share", "draft.md", ".env", "\"/tmp/my report", "src/my\\ report", "https://example.com"
])
func recognizesRelativeAbsoluteAndQuotedPaths(prefix: String) {
    #expect(LayoutTokenKind.atEnd(of: prefix) == .path)
}

@Test(arguments: [
    "`some ghbdsn", "text ``nested ` ghbdsn", "```swift\nlet ghbdsn", "~~~\nordinary-looking words",
    "```\ncode\n```not a closer\nghbdsn", "\n  ```\nplain letters"
])
func protectsTextInsideCodeEvenWhenTheCurrentWordLooksOrdinary(prefix: String) {
    #expect(LayoutTokenKind.atEnd(of: prefix) == .code)
}

@Test(arguments: [
    "/custom ghbdsn", "/custom @person --flag ~/path ghbdsn", "`code` ghbdsn",
    "```swift\nlet x = 1\n```\nghbdsn", "~~~\ncode\n~~~\nghbdsn", "text \\`literal ghbdsn",
    "/custom \"Earlier sentence. ghbdsn", "/custom добрий", "\u{FFFC}ghbdsn"
])
func ordinaryTextAfterProtectedTokensAndCodeRemainsEligible(prefix: String) {
    #expect(LayoutTokenKind.atEnd(of: prefix) == .plainText)
}

@Test
func candidateCannotBypassProtectionByMatchingOnlyAProtectedTokenSuffix() {
    let editor = ContextEditor("/tool-ghbdsn ")
    let capture = LayoutCorrectionContext.capture(
        in: editor, candidate: .init(typed: "ghbdsn", alternate: "привіт"), observedSelection: editor.caret
    )
    #expect(capture == .protected(.slashCommand))
}

@Test
func incompleteOrMissingAXContextDoesNotConfirmACandidate() {
    let candidate = LayoutCandidate(typed: "ghbdsn", alternate: "привіт")
    let beforeSpace = ContextEditor("ghbdsn")
    #expect(LayoutCorrectionContext.capture(
        in: beforeSpace, candidate: candidate, observedSelection: beforeSpace.caret
    ) == .waitingForSpace)

    let unavailable = ContextEditor("ghbdsn ")
    unavailable.reportsText = false
    #expect(LayoutCorrectionContext.capture(
        in: unavailable, candidate: candidate, observedSelection: unavailable.caret
    ) == .unverified)

    let beyondLimit = ContextEditor(String(repeating: "a", count: 8_192) + " ghbdsn ")
    #expect(LayoutCorrectionContext.capture(
        in: beyondLimit, candidate: candidate, observedSelection: beyondLimit.caret
    ) == .unverified)
}

@Test
func aChipInvalidatesTheOldContextEvenIfWordAndCaretStillMatch() throws {
    let candidate = LayoutCandidate(typed: "ghbdsn", alternate: "привіт")
    let before = ContextEditor("/review ghbdsn ")
    guard case .verified(let context) = LayoutCorrectionContext.capture(
        in: before, candidate: candidate, observedSelection: before.caret
    ) else {
        Issue.record("Expected an ordinary argument after the command")
        return
    }

    let after = ContextEditor("\u{FFFC}       ghbdsn ")
    #expect(after.caret == before.caret)
    #expect(!context.matchesText(in: after))

    let decision = LayoutDetection(candidate: candidate, typedLanguage: .english, action: .replace)
    let replacement = try #require(LayoutReplacement(decision: decision, observedSelection: before.caret))
    #expect(replacement.verify(in: after) == .verified(context.target))
    #expect(replacement.attempt(
        in: after, matching: context.target, isCurrent: { true },
        isContextIntact: { context.matchesText(in: after) }
    ) == .skipped)
    #expect(after.writes.isEmpty)

    guard case .verified(let freshContext) = LayoutCorrectionContext.capture(
        in: after, candidate: candidate, observedSelection: after.caret
    ) else {
        Issue.record("Expected a fresh ordinary argument after the chip")
        return
    }
    #expect(freshContext.matchesText(in: after))
}

@Test
func anAdjacentChipIsABoundaryForANewPlainWord() throws {
    let candidate = LayoutCandidate(typed: "ghbdsn", alternate: "привіт")
    let editor = ContextEditor("\u{FFFC}ghbdsn ")
    let decision = LayoutDetection(candidate: candidate, typedLanguage: .english, action: .replace)
    let replacement = try #require(LayoutReplacement(decision: decision, observedSelection: editor.caret))
    guard case .verified(let context) = LayoutCorrectionContext.capture(
        in: editor, candidate: candidate, observedSelection: editor.caret
    ) else {
        Issue.record("An inline chip should delimit the following word")
        return
    }
    #expect(replacement.attempt(
        in: editor, matching: context.target, isCurrent: { true },
        isContextIntact: { context.matchesText(in: editor) }
    ) == .replaced)
    #expect(editor.contents == "\u{FFFC}привіт ")
}

@Test
func detectsAChipRewriteBetweenSelectingAndReplacingTheWord() throws {
    let candidate = LayoutCandidate(typed: "ghbdsn", alternate: "привіт")
    let editor = ContextEditor("/review ghbdsn ")
    let decision = LayoutDetection(candidate: candidate, typedLanguage: .english, action: .replace)
    let replacement = try #require(LayoutReplacement(decision: decision, observedSelection: editor.caret))
    guard case .verified(let context) = LayoutCorrectionContext.capture(
        in: editor, candidate: candidate, observedSelection: editor.caret
    ) else {
        Issue.record("Expected an ordinary argument")
        return
    }

    editor.onSelection = { [weak editor] in editor?.contents = "\u{FFFC}       ghbdsn " }
    #expect(replacement.attempt(
        in: editor, matching: context.target, isCurrent: { true },
        isContextIntact: { context.matchesText(in: editor) }
    ) == .skipped)
    #expect(editor.writes.isEmpty)
}

@Test
func aWordThatMovedWhileSelectedIsNotLeftSelected() throws {
    let candidate = LayoutCandidate(typed: "ghbdsn", alternate: "привіт")
    let editor = ContextEditor("/review ghbdsn ")
    let decision = LayoutDetection(candidate: candidate, typedLanguage: .english, action: .replace)
    let replacement = try #require(LayoutReplacement(decision: decision, observedSelection: editor.caret))
    guard case .verified(let context) = LayoutCorrectionContext.capture(
        in: editor, candidate: candidate, observedSelection: editor.caret
    ) else {
        Issue.record("Expected an ordinary argument")
        return
    }

    // The host folds the command into one attachment character as soon as the word is selected, so the word and
    // its selection move six units to the left.
    editor.onSelection = { [weak editor] in
        editor?.onSelection = nil
        editor?.contents = "\u{FFFC} ghbdsn "
        editor?.caret = NSRange(location: 2, length: 6)
    }
    #expect(replacement.attempt(
        in: editor, matching: context.target, isCurrent: { true },
        isContextIntact: { context.matchesText(in: editor) }
    ) == .skipped)
    #expect(editor.writes.isEmpty)
    #expect(editor.caret == NSRange(location: 9, length: 0))
}

@Test
func anAccessibilityAttachmentInvalidatesAnUnchangedTextSnapshot() {
    let editor = ContextEditor("/review ghbdsn ")
    editor.objects = []
    let candidate = LayoutCandidate(typed: "ghbdsn", alternate: "привіт")
    guard case .verified(let context) = LayoutCorrectionContext.capture(
        in: editor, candidate: candidate, observedSelection: editor.caret
    ) else {
        Issue.record("Expected an ordinary argument with no attachment")
        return
    }
    editor.objects = [NSRange(location: 0, length: 7)]
    #expect(!context.matchesText(in: editor))

    editor.objects = [NSRange(location: 8, length: 6)]
    #expect(LayoutCorrectionContext.capture(
        in: editor, candidate: candidate, observedSelection: editor.caret
    ) == .protected(.inlineObject))
}

private final class ContextEditor: LayoutTextEditing {
    var contents: String
    var caret: NSRange
    var reportsText = true
    var writes: [String] = []
    var objects: [NSRange]?
    var onSelection: (() -> Void)?

    init(_ contents: String) {
        self.contents = contents
        caret = NSRange(location: contents.utf16.count, length: 0)
    }

    func isFocused() -> Bool { true }
    func selection() -> NSRange? { caret }
    func supportsSelectionEditing() -> Bool { true }
    func inlineObjectRanges(in range: NSRange) -> [NSRange]? { objects }

    func text(in range: NSRange) -> String? {
        guard reportsText, NSMaxRange(range) <= contents.utf16.count else { return nil }
        return (contents as NSString).substring(with: range)
    }

    func select(_ range: NSRange) -> Bool {
        caret = range
        onSelection?()
        return true
    }

    func replaceSelection(with text: String) -> Bool {
        writes.append(text)
        contents = (contents as NSString).replacingCharacters(in: caret, with: text)
        caret = NSRange(location: caret.location + text.utf16.count, length: 0)
        return true
    }
}
