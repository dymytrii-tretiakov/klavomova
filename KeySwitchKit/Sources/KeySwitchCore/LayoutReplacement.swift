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

extension LayoutCandidate {
    /// Whether `word`, the text the field holds where the typed word should be, is the host's rendering of it.
    ///
    /// The keys are the only input between the start of the word and the space (the monitor resets on anything
    /// else), but the host can still rewrite the word on that space: automatic capitalization turns the first word of a
    /// sentence into `Ghbdsn`, and the system spelling correction, which sees a word typed in the wrong layout as a
    /// typo, turns `ntrcn` into `nrtcn`. A rewrite is accepted when it keeps the first letter and the length and is at
    /// most two edits away from the typed word (one for words of up to three letters). Keeping the length matters: the
    /// word is found by scanning back to the previous boundary, so a longer word would take in letters that were in the
    /// field before the typing started (a click after `n` followed by `ntrcn` leaves `nntrcn`).
    public func accepts(fieldWord word: String) -> Bool {
        if word.utf16.elementsEqual(typed.utf16) || word == Self.capitalizingFirst(typed) { return true }
        guard let first = word.first, let typedFirst = typed.first,
              first.lowercased() == typedFirst.lowercased(), word.count == typed.count,
              word.allSatisfy({ $0.isLetter || LayoutLanguage.apostrophes.contains($0) }) else { return false }
        let limit = typed.count <= 3 ? 1 : 2
        return Self.editDistance(Array(word.lowercased()), Array(typed.lowercased()), limit: limit) <= limit
    }

    /// Levenshtein distance, cut short once it exceeds `limit`.
    static func editDistance(_ lhs: [Character], _ rhs: [Character], limit: Int) -> Int {
        guard abs(lhs.count - rhs.count) <= limit else { return limit + 1 }
        var previous = Array(0...rhs.count)
        for (i, left) in lhs.enumerated() {
            var current = [i + 1]
            for (j, right) in rhs.enumerated() {
                current.append(min(previous[j + 1] + 1, current[j] + 1, previous[j] + (left == right ? 0 : 1)))
            }
            guard current.min()! <= limit else { return limit + 1 }
            previous = current
        }
        return previous[rhs.count]
    }

    /// The text that replaces `fieldWord`, keeping a capital first letter the host added.
    public func replacement(forFieldWord fieldWord: String) -> String {
        guard fieldWord.first?.isUppercase == true, typed.first?.isUppercase != true else { return alternate }
        return Self.capitalizingFirst(alternate)
    }

    static func capitalizingFirst(_ word: String) -> String {
        guard let first = word.first, first.isLowercase else { return word }
        return first.uppercased() + word.dropFirst()
    }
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
    /// The word as the field held it when the target was verified, which may be the host's rewrite of the typed word.
    public let fieldWord: String

    init(caret: NSRange, wordRange: NSRange, fieldWord: String) {
        self.caret = caret
        self.wordRange = wordRange
        self.fieldWord = fieldWord
    }

    /// Two targets are the same place in the field; the host may still change the word's case in between.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.caret == rhs.caret && lhs.wordRange == rhs.wordRange
    }

    /// Finds the word that ends with the space before `caret` in `text`, the field's text up to the caret.
    ///
    /// `textStartsField` says `text` begins at the start of the field; otherwise a word that fills all of `text` may
    /// continue before it and is not accepted.
    static func locate(
        candidate: LayoutCandidate, in text: String, caret: NSRange, textStartsField: Bool
    ) -> LayoutReplacementVerification {
        guard text.last == " " else { return .waitingForSpace }
        let body = text.dropLast()
        let wordStart = body.lastIndex(where: { LayoutReplacement.isWordBoundary(String($0)) })
            .map { body.index(after: $0) }
        guard wordStart != nil || textStartsField else { return .waitingForSpace }
        let word = String(body[(wordStart ?? body.startIndex)...])
        guard !word.isEmpty, candidate.accepts(fieldWord: word) else { return .waitingForSpace }
        let length = word.utf16.count
        let location = caret.location - 1 - length
        guard location >= 0 else { return .skipped }
        return .verified(.init(caret: caret, wordRange: NSRange(location: location, length: length), fieldWord: word))
    }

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
    ///   - trace: Receives the name of the step an attempt gave up on, for diagnostics. Never given the text.
    public func attempt(
        in editor: some LayoutTextEditing,
        matching target: LayoutReplacementTarget? = nil,
        isCurrent: () -> Bool,
        isContextIntact: () -> Bool = { true },
        waitForEditor: () -> Bool = { false },
        trace: (String) -> Void = { _ in }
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
        let wordStart = originalWord.location
        let replacementLength = candidate.replacement(forFieldWord: verified.fieldWord).utf16.count
        let (newCaretLocation, overflow) = wordStart.addingReportingOverflow(replacementLength + 1)
        /// The word currently in the field, or nil once it is no longer the typed word (or its rewrite) plus a space.
        func currentWord() -> String? {
            guard let text = editor.text(in: originalRange), text.last == " " else { return nil }
            let word = String(text.dropLast())
            return word.utf16.count == originalWord.length && candidate.accepts(fieldWord: word) ? word : nil
        }
        func wordIsIntact() -> Bool { currentWord() != nil }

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

        guard editor.select(originalWord) else { trace("select refused"); return .skipped }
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
        // The case is read again right before the write: the host may capitalize the word while it is selected.
        guard selection == originalWord else {
            trace(selection == caret || selection == nil ? "selection not reported" : "selection moved")
            return .skipped
        }
        guard isContextIntact() else { trace("context changed on select"); return .skipped }
        guard editor.isFocused() else { trace("focus lost on select"); return .skipped }
        guard let word = currentWord() else { trace("word changed on select"); return .skipped }
        let alternate = candidate.replacement(forFieldWord: word)
        guard alternate.utf16.count == replacementLength else { trace("case changed length"); return .skipped }
        guard editor.replaceSelection(with: alternate) else { trace("write refused"); return .skipped }

        let wordEnd = NSRange(location: newCaretLocation - 1, length: 0)
        let newCaret = NSRange(location: newCaretLocation, length: 0)
        let replacementRange = NSRange(location: wordStart, length: replacementLength + 1)
        let replacement = alternate + " "
        func replacementIsWritten() -> Bool {
            editor.text(in: replacementRange)?.utf16.elementsEqual(replacement.utf16) == true
        }
        var isWritten = replacementIsWritten()
        // An asynchronous host can still report the old text for a moment after accepting the write.
        while !isWritten, wordIsIntact(), waitForEditor() {
            isWritten = replacementIsWritten()
        }
        guard isWritten else { trace(wordIsIntact() ? "write not reported" : "write differs"); return .skipped }
        // The word is gone, so the rollback has nothing left to restore. From here on the only risk is a
        // selection left on the corrected text, which the next keystroke would overwrite.
        finished = true
        guard editor.isFocused() else { trace("focus lost after write"); return .skipped }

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
              Self.isNearObservedCaret(caret.location, observedCaret) else {
            return .skipped
        }
        // Room for a rewrite up to two letters longer, the space, and the boundary before the word.
        let window = min(caret.location, candidate.typed.utf16.count + 8)
        guard window > 0 else { return .waitingForSpace }
        let range = NSRange(location: caret.location - window, length: window)
        guard let text = editor.text(in: range), text.utf16.count == window else { return .skipped }
        return LayoutReplacementTarget.locate(
            candidate: candidate, in: text, caret: caret, textStartsField: range.location == 0
        )
    }

    /// The caret is where it was observed on the space, one further once the space is committed, or up to two more
    /// when the host rewrote the word into a longer one. A caret before it was moved by someone else.
    static func isNearObservedCaret(_ caret: Int, _ observed: Int) -> Bool {
        caret >= observed && caret <= observed + 3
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
              let selected = editor.text(in: selection), candidate.accepts(fieldWord: selected) else { return }
        let end = selection.upperBound
        let isFollowedBySpace = editor.text(in: NSRange(location: end, length: 1)) == " "
        _ = editor.select(NSRange(location: isFollowedBySpace ? end + 1 : end, length: 0))
    }
}
