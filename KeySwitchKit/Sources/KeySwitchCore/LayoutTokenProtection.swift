import CryptoKit
import Foundation

public enum LayoutTokenKind: Equatable, Sendable {
    case plainText
    case slashCommand
    case mention
    case path
    case flag
    case code
    case inlineObject

    public static func atEnd(of prefix: String) -> Self {
        var scanner = TokenScanner(prefix)
        return scanner.scan()
    }
}

private struct TokenScanner {
    private enum Code {
        case inline(Int)
        case fence(Character, Int)
    }

    private let characters: [Character]
    private var code: Code?
    private var quote: Character?
    private var token: [Character] = []
    private var lineIndent: Int? = 0
    private var offset = 0

    init(_ prefix: String) {
        characters = Array(prefix)
    }

    mutating func scan() -> LayoutTokenKind {
        while offset < characters.count {
            let character = characters[offset]
            let atFenceStart = lineIndent.map { $0 <= 3 } == true
            advanceLine(with: character)

            if character == "`" || character == "~" {
                let count = delimiterCount(character)
                if consumeCodeDelimiter(character, count: count, atFenceStart: atFenceStart) {
                    offset += count
                    continue
                }
                if count > 1 {
                    token.append(contentsOf: characters[offset..<(offset + count)])
                    offset += count
                    continue
                }
            }
            if code != nil {
                offset += 1
                continue
            }

            switch character {
            case "\u{FFFC}":
                token.removeAll(keepingCapacity: true)
                quote = nil
            case "\\" where offset + 1 < characters.count && isEscaped(characters[offset + 1]):
                token.append(character)
                offset += 1
                let escaped = characters[offset]
                advanceLine(with: escaped)
                token.append(escaped)
            case "\"", "'":
                if quote == character {
                    quote = nil
                } else if quote == nil, allowsQuote() {
                    quote = character
                }
                token.append(character)
            case "{" where quote == nil && stripWrappers(token).elementsEqual("@"):
                quote = "}"
                token.append(character)
            case "}" where quote == "}":
                quote = nil
                token.append(character)
            case _ where character.isWhitespace && quote == nil:
                token.removeAll(keepingCapacity: true)
            default:
                token.append(character)
            }
            offset += 1
        }
        if code != nil { return .code }
        return classifyToken()
    }

    private mutating func advanceLine(with character: Character) {
        if character.isNewline {
            lineIndent = 0
        } else if character == " ", let indent = lineIndent {
            lineIndent = indent + 1
        } else {
            lineIndent = nil
        }
    }

    private func delimiterCount(_ character: Character) -> Int {
        characters[offset...].prefix(while: { $0 == character }).count
    }

    private mutating func consumeCodeDelimiter(_ character: Character, count: Int, atFenceStart: Bool) -> Bool {
        switch code {
        case .inline(let length):
            if character == "`", count == length { code = nil }
            return true
        case .fence(let marker, let length):
            if character == marker, count >= length, atFenceStart,
               characters.dropFirst(offset + count).prefix(while: { !$0.isNewline }).allSatisfy(\.isWhitespace) {
                code = nil
            }
            return true
        case nil where atFenceStart && count >= 3:
            code = .fence(character, count)
        case nil where character == "`":
            code = .inline(count)
        case nil:
            return false
        }
        token.removeAll(keepingCapacity: true)
        return true
    }

    private func isEscaped(_ character: Character) -> Bool {
        character.isWhitespace || ["`", "\\", "'", "\""].contains(character)
    }

    private func allowsQuote() -> Bool {
        let unwrapped = stripWrappers(token)
        return unwrapped.isEmpty || unwrapped.elementsEqual("@") || token.last == "="
            || token.contains("/") || token.contains("\\")
    }

    private func stripWrappers(_ token: [Character]) -> ArraySlice<Character> {
        token.drop(while: { "([{<\"'“‘".contains($0) })
    }

    private func classifyToken() -> LayoutTokenKind {
        let value = stripWrappers(token)
        if value.contains("@") { return .mention }
        if value.first == "-", value.dropFirst().first.map({ $0 == "-" || $0.isLetter }) ?? true {
            return .flag
        }
        if value.first == "/", !value.dropFirst().contains("/") { return .slashCommand }
        if value.contains("/") || value.contains("\\") { return .path }
        if let dot = value.lastIndex(of: ".") {
            let extensionText = value[value.index(after: dot)...].prefix(while: { !")]}>\"'”’,".contains($0) })
            if !extensionText.isEmpty, extensionText.count <= 16,
               extensionText.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) {
                return .path
            }
        }
        return .plainText
    }
}

public struct LayoutCorrectionContext: Equatable, Sendable {
    private static let maxPrefixLength = 8_192
    public let target: LayoutReplacementTarget
    private let digest: SHA256Digest
    private let inlineObjects: [NSRange]?

    /// `leadingText` is the text before the word. The word itself is verified separately, in the forms
    /// `LayoutCandidate.form(of:)` accepts, so a host that capitalizes it does not invalidate the context.
    private init(target: LayoutReplacementTarget, leadingText: String, inlineObjects: [NSRange]?) {
        self.target = target
        self.inlineObjects = inlineObjects
        digest = SHA256.hash(data: Data(leadingText.utf8))
    }

    public enum Capture: Equatable {
        case waitingForSpace
        case protected(LayoutTokenKind)
        case unverified
        case verified(LayoutCorrectionContext)
    }

    public static func capture(
        in editor: some LayoutTextEditing,
        candidate: LayoutCandidate,
        observedSelection: NSRange
    ) -> Capture {
        guard editor.isFocused(), let caret = editor.selection(), caret.length == 0,
              observedSelection.length == 0, observedSelection.location >= 0,
              observedSelection.location <= maxPrefixLength,
              LayoutReplacement.isNearObservedCaret(caret.location, observedSelection.location),
              caret.location <= maxPrefixLength, !candidate.typed.isEmpty else { return .unverified }
        guard caret.location > 0 else { return .waitingForSpace }
        let range = NSRange(location: 0, length: caret.location)
        guard let prefix = editor.text(in: range), prefix.utf16.count == range.length else { return .unverified }
        guard prefix.last == " " else { return .waitingForSpace }

        let kind = LayoutTokenKind.atEnd(of: String(prefix.dropLast()))
        guard kind == .plainText else { return .protected(kind) }
        guard case .verified(let target) = LayoutReplacementTarget.locate(
            candidate: candidate, in: prefix, caret: caret, textStartsField: true
        ) else { return .waitingForSpace }
        let leadingText = String(prefix.utf16.prefix(target.wordRange.location)) ?? ""
        let inlineObjects = editor.inlineObjectRanges(in: range)
        if inlineObjects?.contains(where: { NSIntersectionRange($0, target.wordRange).length > 0 }) == true {
            return .protected(.inlineObject)
        }
        return .verified(Self(target: target, leadingText: leadingText, inlineObjects: inlineObjects))
    }

    public func matchesText(in editor: some LayoutTextEditing) -> Bool {
        let range = NSRange(location: 0, length: target.caret.location)
        let leading = NSRange(location: 0, length: target.wordRange.location)
        let leadingText = leading.length == 0 ? "" : editor.text(in: leading)
        guard let leadingText, leadingText.utf16.count == leading.length else { return false }
        return SHA256.hash(data: Data(leadingText.utf8)) == digest && editor.inlineObjectRanges(in: range) == inlineObjects
    }
}
