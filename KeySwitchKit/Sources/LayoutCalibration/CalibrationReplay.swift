import Foundation
import KeySwitchCore
import KeySwitchPlatform
import Synchronization

final class CachedSystemSpelling: LayoutSpelling {
    private let system = MacLayoutSpelling()
    private let values = Mutex<[LayoutException: SpellingValidity]>([:])

    func validity(of word: String, in language: LayoutLanguage) -> SpellingValidity {
        let key = LayoutException(word: word, language: language)
        return values.withLock { cache in
            if let cached = cache[key] { return cached }
            let result = system.validity(of: word, in: language)
            cache[key] = result
            return result
        }
    }

    var hadUnavailableDictionary: Bool {
        values.withLock { $0.values.contains(.unavailable) }
    }
}

struct CalibrationReplay {
    fileprivate struct KeyPair {
        let typed: Character
        let alternate: Character
    }

    struct InjectedWord {
        let typed: String
        fileprivate let keys: [KeyPair]
    }

    private let englishKeys: [Character: KeyPair]
    private let ukrainianKeys: [Character: KeyPair]
    let englishSource: String
    private var detector: LayoutDetector
    private var editor = ReplayEditor(prefix: "")

    @MainActor
    init?(spelling: any LayoutSpelling) {
        guard let layouts = MacKeyboardLayouts() else { return nil }
        let english = layouts.alternate(of: .ukrainian)
        englishSource = english.rawValue
        englishKeys = Self.keyPairs(from: english, in: layouts)
        ukrainianKeys = Self.keyPairs(from: .ukrainian, in: layouts)
        detector = LayoutDetector(spelling: spelling)
    }

    mutating func beginField() {
        editor.prefix = ""
        detector.resetContext()
    }

    /// Reverses the actual system mapping for a naturally typed word before any dictionary lookup.
    func mistyped(_ intended: String, intendedLanguage: LayoutLanguage) -> InjectedWord? {
        let mapping = keys(for: intendedLanguage)
        var result = ""
        var misdirectedKeys: [KeyPair] = []
        for character in intended {
            guard let pair = mapping[character], !pair.alternate.isWhitespace else { return nil }
            result.append(pair.alternate)
            misdirectedKeys.append(KeyPair(typed: pair.alternate, alternate: pair.typed))
        }
        guard !result.utf16.elementsEqual(intended.utf16) else { return nil }
        return InjectedWord(typed: result, keys: misdirectedKeys)
    }

    mutating func commitWithoutCorrection(_ text: String) {
        editor.prefix += text
        detector.resetContext()
    }

    mutating func observe(_ token: String, in language: LayoutLanguage, injected: InjectedWord? = nil) -> CalibrationOutcome {
        var buffer = LayoutInputBuffer()
        if let injected {
            for pair in injected.keys {
                buffer.append(typed: pair.typed, alternate: pair.alternate)
            }
        } else {
            let mapping = keys(for: language)
            for character in token {
                if let pair = mapping[character] {
                    buffer.append(typed: pair.typed, alternate: pair.alternate)
                } else {
                    buffer.reset()
                }
            }
        }

        editor.prefix += token + " "
        let caret = NSRange(location: editor.prefix.utf16.count, length: 0)
        guard let candidate = buffer.finishWord(),
              case .verified = LayoutCorrectionContext.capture(
                  in: editor, candidate: candidate, observedSelection: caret
              ) else {
            detector.resetContext()
            return .keep
        }
        let decision = detector.evaluate(candidate, typedLanguage: language)
        return CalibrationOutcome(action: decision.action, alternate: candidate.alternate)
    }

    private func keys(for language: LayoutLanguage) -> [Character: KeyPair] {
        language == .english ? englishKeys : ukrainianKeys
    }

    private static func keyPairs(from layout: MacKeyboardLayout, in layouts: MacKeyboardLayouts) -> [Character: KeyPair] {
        var result: [Character: KeyPair] = [:]
        for shifted in [false, true] {
            for code in UInt16(0)...127 {
                guard let pair = layouts.characters(
                    for: code, in: layout, keyboardType: 40, shifted: shifted, capsLocked: false
                ), result[pair.typed] == nil else { continue }
                result[pair.typed] = KeyPair(typed: pair.typed, alternate: pair.alternate)
            }
        }
        return result
    }
}

private struct ReplayEditor: LayoutTextEditing {
    var prefix: String

    func isFocused() -> Bool { true }

    func selection() -> NSRange? {
        NSRange(location: prefix.utf16.count, length: 0)
    }

    func text(in range: NSRange) -> String? {
        guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= prefix.utf16.count else { return nil }
        return (prefix as NSString).substring(with: range)
    }

    func supportsSelectionEditing() -> Bool { false }
    func select(_ range: NSRange) -> Bool { false }
    func replaceSelection(with text: String) -> Bool { false }
}
