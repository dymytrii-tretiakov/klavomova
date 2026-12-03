import Foundation

public enum LayoutExceptionImportError: Error, Equatable, Sendable {
    case tooLarge
    case invalidUTF8
    case invalidLine(Int)
}

public enum LayoutExceptionImport {
    public static let maximumBytes = 1_048_576

    public static func parse(_ data: Data, language: LayoutLanguage) throws -> [LayoutException] {
        guard data.count <= maximumBytes else { throw LayoutExceptionImportError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw LayoutExceptionImportError.invalidUTF8 }
        let body = text.first == "\u{FEFF}" ? text.dropFirst() : text[...]
        return try body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .enumerated().compactMap { index, line in
                let term = line.trimmingCharacters(in: .whitespaces)
                guard !term.isEmpty else { return nil }
                guard !term.contains(where: \.isWhitespace),
                      !term.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                    throw LayoutExceptionImportError.invalidLine(index + 1)
                }
                return LayoutException(word: term, language: language)
            }
    }
}
