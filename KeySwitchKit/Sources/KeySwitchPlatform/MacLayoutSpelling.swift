import AppKit
import KeySwitchCore

public struct MacLayoutSpelling: LayoutSpelling {
    public init() {}

    public func validity(of word: String, in language: LayoutLanguage) -> SpellingValidity {
        let languageCode = language == .english ? "en" : "uk"
        let checker = NSSpellChecker.shared
        guard checker.availableLanguages.contains(languageCode) else { return .unavailable }

        var wordCount = -1
        let misspelled = checker.checkSpelling(
            of: word, startingAt: 0, language: languageCode, wrap: false,
            inSpellDocumentWithTag: 0, wordCount: &wordCount
        )
        // A failed spell service can return NSNotFound without reporting a word count.
        guard wordCount >= 0 else { return .unavailable }
        return wordCount == 1 && misspelled.location == NSNotFound ? .valid : .invalid
    }
}
