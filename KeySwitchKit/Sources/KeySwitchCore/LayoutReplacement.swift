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

    public func attempt(
        in editor: some LayoutTextEditing,
        matching target: LayoutReplacementTarget? = nil,
        isCurrent: () -> Bool,
        canRestoreSelection: () -> Bool,
        isContextIntact: () -> Bool = { true }
    ) -> LayoutReplacementResult {
        func isActive() -> Bool {
            isCurrent() && editor.isFocused() && isCurrent()
        }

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
        guard !overflow, newCaretLocation != NSNotFound,
              editor.supportsSelectionEditing(),
              isActive(), isContextIntact(), editor.selection() == caret, isCurrent() else { return .skipped }

        var textWasVerified = false
        defer {
            if !textWasVerified {
                restoreOriginalCaret(
                    in: editor, caret: caret, wordRange: originalWord, originalRange: originalRange,
                    expectedText: original, canRestore: canRestoreSelection
                )
            }
        }

        guard editor.select(originalWord),
              editor.text(in: originalRange)?.utf16.elementsEqual(original.utf16) == true,
              isContextIntact(),
              isActive(), editor.selection() == originalWord, isCurrent(),
              editor.replaceSelection(with: candidate.alternate) else { return .skipped }

        let replacementWord = NSRange(location: wordStart, length: replacementLength)
        let wordEnd = NSRange(location: newCaretLocation - 1, length: 0)
        let newCaret = NSRange(location: newCaretLocation, length: 0)
        let replacementRange = NSRange(location: wordStart, length: replacementLength + 1)
        let replacement = candidate.alternate + " "
        guard isActive(), let selection = editor.selection(),
              [replacementWord, wordEnd, newCaret, caret].contains(selection),
              editor.text(in: replacementRange)?.utf16.elementsEqual(replacement.utf16) == true,
              isCurrent() else { return .skipped }
        textWasVerified = true

        if selection != newCaret {
            guard editor.selection() == selection, isCurrent(),
                  editor.select(newCaret), isActive(), editor.selection() == newCaret, isCurrent() else {
                return .skipped
            }
        }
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

    private func restoreOriginalCaret(
        in editor: some LayoutTextEditing,
        caret: NSRange,
        wordRange: NSRange,
        originalRange: NSRange,
        expectedText: String,
        canRestore: () -> Bool
    ) {
        guard canRestore(), editor.isFocused(), editor.selection() == wordRange,
              editor.text(in: originalRange)?.utf16.elementsEqual(expectedText.utf16) == true,
              editor.selection() == wordRange, canRestore() else { return }
        _ = editor.select(caret)
    }
}
