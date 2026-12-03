import Foundation

public protocol LayoutTextEditing {
    func isFocused() -> Bool
    func selection() -> NSRange?
    func text(in range: NSRange) -> String?
    func inlineObjectRanges(in range: NSRange) -> [NSRange]?
    func supportsSelectionEditing() -> Bool
    func select(_ range: NSRange) -> Bool
    func replaceSelection(with text: String) -> Bool
}

extension LayoutTextEditing {
    public func inlineObjectRanges(in range: NSRange) -> [NSRange]? { nil }
}

public enum LayoutReplacementResult: Equatable {
    case waitingForSpace
    case skipped
    case replaced
}

public enum LayoutReplacementTrigger {
    case automatic
    case userRequested
}

public struct LayoutReplacementTarget: Equatable, Sendable {
    public let caret: NSRange
    public let wordRange: NSRange

    fileprivate var originalRange: NSRange {
        NSRange(location: wordRange.location, length: wordRange.length + 1)
    }
}

public enum LayoutReplacementVerification: Equatable {
    case waitingForSpace
    case skipped
    case verified(LayoutReplacementTarget)
}

public struct LayoutReplacement {
    private let candidate: LayoutCandidate
    private let observedCaret: Int

    public init?(
        decision: LayoutDetection, observedSelection: NSRange, trigger: LayoutReplacementTrigger = .automatic
    ) {
        guard decision.action == .replace || (trigger == .userRequested && decision.action == .suggest),
              observedSelection.length == 0,
              observedSelection.location >= 0,
              observedSelection.location != NSNotFound,
              !decision.candidate.typed.isEmpty,
              !decision.candidate.alternate.isEmpty,
              !decision.candidate.typed.contains(where: \.isWhitespace),
              !decision.candidate.alternate.contains(where: \.isWhitespace) else {
            return nil
        }
        candidate = decision.candidate
        observedCaret = observedSelection.location
    }

    /// Replaces the verified word by selecting it and writing over the selection.
    ///
    /// Selecting the word is the only moment the user's text is at risk: a keystroke that lands while the word is
    /// selected overwrites it. So every check that does not need the selection runs before `select`, the time between
    /// `select` and the write is kept as short as possible, and any attempt that selected the word but did not finish
    /// puts the caret back whenever the word is still there unchanged, whether or not new input has arrived.
    ///
    /// - Parameters:
    ///   - isCurrent: No newer input has been observed and the attempt is still within its time budget. Checked
    ///     only before the word is selected; afterwards the field's own state decides (see `waitForEditor`).
    ///   - isContextIntact: The text before the caret still matches the context the decision was made on.
    ///   - waitForEditor: Called when a value read back after `select` or after the write is still the previous one,
    ///     which hosts that update accessibility values asynchronously (Chromium, Electron) report for a while. It
    ///     should pause briefly and return whether another read is worthwhile; return `false` once new input arrived
    ///     or the time budget is spent, so the word is never held selected for long.
    public func attempt(
        in editor: some LayoutTextEditing,
        matching target: LayoutReplacementTarget? = nil,
        isCurrent: () -> Bool,
        isContextIntact: () -> Bool = { true },
        waitForEditor: () -> Bool = { false }
    ) -> LayoutReplacementResult {
        guard isCurrent() else { return .skipped }
        let verified: LayoutReplacementTarget
        switch verify(in: editor) {
        case .waitingForSpace: return target == nil ? .waitingForSpace : .skipped
        case .skipped: return .skipped
        case .verified(let value):
            guard target == nil || target == value else { return .skipped }
            verified = value
        }

        let caret = verified.caret
        let originalWord = verified.wordRange
        let originalRange = verified.originalRange
        let original = candidate.typed + " "
        let wordStart = originalWord.location
        let replacementLength = candidate.alternate.utf16.count
        let (newCaretLocation, overflow) = wordStart.addingReportingOverflow(replacementLength + 1)
        func wordIsIntact() -> Bool {
            editor.text(in: originalRange)?.utf16.elementsEqual(original.utf16) == true
        }

        // Everything that can be decided without the selection is decided here, with the slow context check first,
        // so that the last checks before `select` are also the most recent ones.
        guard !overflow, newCaretLocation != NSNotFound,
              editor.supportsSelectionEditing(),
              isCurrent(), isContextIntact(),
              editor.isFocused(), editor.selection() == caret, isCurrent() else { return .skipped }

        var finished = false
        defer {
            if !finished { restoreOriginalCaret(in: editor, caret: caret, isWordIntact: wordIsIntact) }
        }

        guard editor.select(originalWord) else { return .skipped }
        var selection = editor.selection()
        // A stale read still reports the old caret (or nothing); anything else means the field moved on.
        while selection != originalWord, selection == caret || selection == nil, wordIsIntact(), waitForEditor() {
            selection = editor.selection()
        }
        // New input may have arrived since `select`. Writing now is no riskier than rolling back: both are one
        // accessibility call racing that keystroke, and both are guarded by the same reads. Writing gives the user
        // the corrected word and lets the pending keystroke land after it, so the write wins when it is still safe.
        // Some hosts rewrite the text before the word (for example turning a command into an inline chip) in
        // reaction to the selection change itself, so the context is checked once more now that it is selected.
        guard selection == originalWord, isContextIntact(), editor.isFocused(), wordIsIntact(),
              editor.replaceSelection(with: candidate.alternate) else { return .skipped }

        let replacementWord = NSRange(location: wordStart, length: replacementLength)
        let wordEnd = NSRange(location: newCaretLocation - 1, length: 0)
        let newCaret = NSRange(location: newCaretLocation, length: 0)
        let replacementRange = NSRange(location: wordStart, length: replacementLength + 1)
        let replacement = candidate.alternate + " "
        func replacementIsWritten() -> Bool {
            editor.text(in: replacementRange)?.utf16.elementsEqual(replacement.utf16) == true
        }
        var isWritten = replacementIsWritten()
        // An asynchronous host can still report the old text for a moment after accepting the write.
        while !isWritten, wordIsIntact(), waitForEditor() {
            isWritten = replacementIsWritten()
        }
        guard isWritten else { return .skipped }
        // The word is gone, so the rollback has nothing left to restore. From here on the only risk is a
        // selection left on the corrected text, which the next keystroke would overwrite.
        finished = true
        guard editor.isFocused() else { return .skipped }

        let after = editor.selection()
        if after == newCaret { return .replaced }
        if let after {
            if after.length == 0 {
                // A caret anywhere but at the end of the word or at its old place was moved by the user or the host.
                guard after == wordEnd || after == caret else { return .skipped }
            } else {
                // Some hosts leave the inserted text selected. A selection that does not touch it is the user's.
                guard NSIntersectionRange(after, replacementRange).length > 0 else { return .skipped }
            }
        }
        // The caret goes after the space even if new input arrived or the selection could not be read.
        guard editor.select(newCaret) else { return .skipped }
        var placed = editor.selection()
        while placed != newCaret, placed == after, waitForEditor() {
            placed = editor.selection()
        }
        guard placed == newCaret else { return .skipped }
        return .replaced
    }

    public func verify(in editor: some LayoutTextEditing) -> LayoutReplacementVerification {
        guard editor.isFocused(), let caret = editor.selection(), caret.length == 0,
              caret.location != NSNotFound,
              caret.location == observedCaret || caret.location == observedCaret + 1 else {
            return .skipped
        }
        let original = candidate.typed + " "
        let length = original.utf16.count
        guard caret.location >= length else { return .waitingForSpace }
        let start = caret.location - length
        let range = NSRange(location: start, length: length)
        guard let actual = editor.text(in: range) else { return .skipped }
        guard actual.utf16.elementsEqual(original.utf16) else { return .waitingForSpace }
        if start > 0 {
            let preceding = editor.text(in: NSRange(location: start - 1, length: 1))
            guard let preceding, Self.isWordBoundary(preceding) else { return .skipped }
        }
        return .verified(.init(caret: caret, wordRange: NSRange(location: start, length: length - 1)))
    }

    static func isWordBoundary(_ character: String) -> Bool {
        character == "\u{FFFC}" || (character.count == 1 && character.allSatisfy(\.isWhitespace))
    }

    /// Puts the caret back after an attempt that selected the word but did not replace it.
    ///
    /// This deliberately ignores whether new input has arrived: that input is exactly what would overwrite a word
    /// left selected. It also does not require the reported selection to be the word, because asynchronous hosts can
    /// still report the old caret while the word is selected. It only stays away when the word has changed (the
    /// user's keystroke or our write already landed, so the field is no longer ours to touch) or when the field
    /// reports a collapsed caret somewhere else, which proves the word is no longer selected. A word that merely
    /// moved while selected is released where it now is.
    private func restoreOriginalCaret(
        in editor: some LayoutTextEditing,
        caret: NSRange,
        isWordIntact: () -> Bool
    ) {
        guard editor.isFocused() else { return }
        let selection = editor.selection()
        if isWordIntact() {
            if let selection, selection.length == 0, selection != caret { return }
            _ = editor.select(caret)
            return
        }
        // The host can move the text in reaction to the selection itself, for example by folding a command before
        // the word into a single attachment character. The word is then no longer where it was, but a selection
        // that still holds exactly the typed word is still ours to release.
        guard let selection, selection.length > 0,
              editor.text(in: selection)?.utf16.elementsEqual(candidate.typed.utf16) == true else { return }
        let end = selection.upperBound
        let isFollowedBySpace = editor.text(in: NSRange(location: end, length: 1)) == " "
        _ = editor.select(NSRange(location: isFollowedBySpace ? end + 1 : end, length: 0))
    }
}
