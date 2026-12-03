import Foundation
import KeySwitchCore
import KeySwitchPlatform
import Testing

@MainActor
@Test
func exceptionMatchesExactSpellingAndLanguageAndSurvivesReload() throws {
    let suite = "app.layoutflip.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = MacLayoutExceptions(defaults: defaults)
    let saved = LayoutException(word: "API", language: .english)

    store.remember(saved)
    store.remember(saved)
    let reopened = MacLayoutExceptions(defaults: defaults)
    #expect(reopened.entries == [saved])
    #expect(reopened.contains(saved))
    #expect(!reopened.contains(.init(word: "api", language: .english)))
    #expect(!reopened.contains(.init(word: "API", language: .ukrainian)))

    reopened.remove(saved)
    #expect(MacLayoutExceptions(defaults: defaults).entries.isEmpty)
}

@Test
func popupPrefersAboveAndFallsBelowWhenThereIsNoRoomAbove() {
    let screen = CGRect(x: -500, y: 40, width: 500, height: 360)
    let size = CGSize(width: 200, height: 60)
    let middle = CGRect(x: -60, y: 180, width: 20, height: 20)
    let top = CGRect(x: -110, y: 370, width: 20, height: 20)

    #expect(MacSuggestionPlacement.frame(anchor: middle, size: size, visibleFrame: screen)
        == CGRect(x: -200, y: 206, width: 200, height: 60))
    #expect(MacSuggestionPlacement.frame(anchor: top, size: size, visibleFrame: screen)
        == CGRect(x: -200, y: 304, width: 200, height: 60))
    #expect(MacSuggestionPlacement.frame(
        anchor: middle, size: CGSize(width: 200, height: 300), visibleFrame: screen
    ) == nil)
}

@Test
func quartzCoordinatesConvertOnScreensAboveAndBelowThePrimaryDisplay() {
    let top: CGFloat = 900
    #expect(MacSuggestionPlacement.appKitRect(
        CGRect(x: -200, y: -160, width: 50, height: 20), primaryScreenTop: top
    ) == CGRect(x: -200, y: 1040, width: 50, height: 20))
    #expect(MacSuggestionPlacement.appKitRect(
        CGRect(x: 120, y: 980, width: 0, height: 18), primaryScreenTop: top
    ) == CGRect(x: 120, y: -98, width: 0, height: 18))
}
