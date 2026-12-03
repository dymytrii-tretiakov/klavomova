import Foundation
import KeySwitchCore
import KeySwitchPlatform
import Testing

@MainActor
@Test func profilesAreIndependentAndDeletingOneRestoresAutomaticMode() throws {
    let name = "profile-test-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = MacLayoutApplicationProfiles(defaults: defaults)
    let first = LayoutApplicationProfile(bundleIdentifier: "com.example.first", name: "First", mode: .suggestionsOnly)
    let second = LayoutApplicationProfile(bundleIdentifier: "com.example.second", name: "Second", mode: .disabled)
    store.save(first)
    store.save(second)
    let reloaded = MacLayoutApplicationProfiles(defaults: defaults)
    #expect(reloaded.mode(for: first.id) == .suggestionsOnly)
    #expect(reloaded.mode(for: second.id) == .disabled)
    #expect(reloaded.mode(for: nil) == .automatic)
    reloaded.remove(first.id)
    #expect(MacLayoutApplicationProfiles(defaults: defaults).mode(for: first.id) == .automatic)
    #expect(reloaded.entries == [second])
}

@MainActor
@Test func importedTermsDeduplicatePerLanguageAndRemainRemovableAfterRestart() throws {
    let name = "import-test-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = MacLayoutExceptions(defaults: defaults)
    let remembered = LayoutException(word: "SwiftUI", language: .english)
    let imported = try LayoutExceptionImport.parse(Data("SwiftUI\r\nUIKit\r\nUIKit\n".utf8), language: .english)
    store.remember(remembered)
    #expect(store.importEntries(imported) == 1)
    #expect(store.importEntries(imported) == 0)
    let ukTerm = LayoutException(word: "SwiftUI", language: .ukrainian)
    #expect(store.importEntries([ukTerm]) == 1)
    let reloaded = MacLayoutExceptions(defaults: defaults)
    #expect(reloaded.contains(ukTerm))
    reloaded.remove(remembered)
    #expect(!MacLayoutExceptions(defaults: defaults).contains(remembered))
    #expect(reloaded.contains(ukTerm))
}
