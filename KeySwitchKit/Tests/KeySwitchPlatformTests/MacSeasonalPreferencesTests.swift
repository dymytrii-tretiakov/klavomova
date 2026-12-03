import Foundation
import KeySwitchCore
import KeySwitchPlatform
import Testing

@MainActor struct MacSeasonalPreferencesTests {
    @Test func independentEffectsPersistAndAreHiddenOutsideTheSeason() throws {
        let suite = "MacSeasonalPreferencesTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let winter = try Date("2027-01-05T12:00:00Z", strategy: .iso8601)
        let summer = try Date("2027-07-01T12:00:00Z", strategy: .iso8601)
        var date = winter
        let settings = MacSeasonalPreferences(defaults: defaults, now: { date })

        #expect(settings.isInSeason)
        #expect(settings.visibleEffects.isEmpty)
        settings.setEnabled(true, for: .garland)
        #expect(settings.visibleEffects == [.garland])
        settings.setEnabled(true, for: .snow)
        #expect(settings.visibleEffects == [.garland, .snow])
        settings.setEnabled(false, for: .garland)
        #expect(settings.visibleEffects == [.snow])
        #expect(MacSeasonalPreferences(defaults: defaults, now: { winter }).visibleEffects == [.snow])

        date = summer
        settings.refreshSeason()
        #expect(!settings.isInSeason)
        #expect(settings.visibleEffects.isEmpty)
        settings.setEnabled(false, for: .snow)
        date = winter
        settings.refreshSeason()
        #expect(settings.visibleEffects == [.snow])
    }
}
