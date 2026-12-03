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

    @Test func previewShowsEffectsOutOfSeasonOnlyWhereAllowed() throws {
        let suite = "MacSeasonalPreferencesTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let winter = try Date("2027-01-05T12:00:00Z", strategy: .iso8601)
        let summer = try Date("2027-07-01T12:00:00Z", strategy: .iso8601)
        var date = summer
        let settings = MacSeasonalPreferences(defaults: defaults, allowsPreview: true, now: { date })

        #expect(settings.canPreview)
        #expect(!settings.isAvailable)
        settings.setEnabled(true, for: .garland)
        #expect(settings.visibleEffects.isEmpty)

        settings.setPreviewing(true)
        #expect(settings.isAvailable)
        settings.setEnabled(true, for: .garland)
        #expect(settings.visibleEffects == [.garland])
        #expect(MacSeasonalPreferences(defaults: defaults, allowsPreview: true, now: { summer }).visibleEffects == [.garland])

        // A build without the preview ignores the stored switch.
        let release = MacSeasonalPreferences(defaults: defaults, now: { summer })
        #expect(!release.canPreview)
        #expect(!release.isPreviewing)
        #expect(release.visibleEffects.isEmpty)
        release.setPreviewing(true)
        #expect(!release.isAvailable)

        date = winter
        settings.refreshSeason()
        #expect(!settings.canPreview)
        #expect(settings.visibleEffects == [.garland])
        settings.setPreviewing(false)
        #expect(settings.visibleEffects == [.garland])
    }

    @Test func eachSeasonIsAnnouncedOnceAndOnlyWhileNothingIsTurnedOn() throws {
        let suite = "MacSeasonalPreferencesTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var date = try Date("2026-12-03T12:00:00Z", strategy: .iso8601)
        let settings = MacSeasonalPreferences(defaults: defaults, allowsPreview: true, now: { date })

        settings.setPreviewing(true)
        #expect(settings.seasonToAnnounce == nil)

        date = try Date("2026-12-20T12:00:00Z", strategy: .iso8601)
        settings.refreshSeason()
        #expect(settings.seasonToAnnounce == 2026)
        settings.markAnnounced(season: 2026)
        #expect(settings.seasonToAnnounce == nil)
        date = try Date("2027-01-10T12:00:00Z", strategy: .iso8601)
        #expect(MacSeasonalPreferences(defaults: defaults, now: { date }).seasonToAnnounce == nil)

        date = try Date("2027-12-18T12:00:00Z", strategy: .iso8601)
        settings.refreshSeason()
        #expect(settings.seasonToAnnounce == 2027)
        settings.setEnabled(true, for: .snow)
        #expect(settings.seasonToAnnounce == nil)
    }

    @Test func aSeasonsChoicesEndWithItAndTheNextSeasonStartsOff() throws {
        let suite = "MacSeasonalPreferencesTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var date = try Date("2026-12-24T12:00:00Z", strategy: .iso8601)
        let settings = MacSeasonalPreferences(defaults: defaults, now: { date })
        settings.setEnabled(true, for: .garland)
        settings.setEnabled(true, for: .snow)
        #expect(settings.seasonToIntroduce == nil)

        date = try Date("2027-01-16T12:00:00Z", strategy: .iso8601)
        settings.refreshSeason()
        #expect(settings.visibleEffects.isEmpty)
        settings.setEnabled(true, for: .garland)
        #expect(settings.visibleEffects.isEmpty)

        date = try Date("2027-12-18T12:00:00Z", strategy: .iso8601)
        settings.refreshSeason()
        #expect(settings.visibleEffects.isEmpty)
        #expect(settings.selectedEffects.isEmpty)
        #expect(MacSeasonalPreferences(defaults: defaults, now: { date }).selectedEffects.isEmpty)
        #expect(settings.seasonToIntroduce == 2027)
        settings.markIntroduced(season: 2027)
        #expect(settings.seasonToIntroduce == nil)
        #expect(settings.seasonToAnnounce == 2027)
    }
}
