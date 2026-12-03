import Foundation
import KeySwitchCore
import Observation

@MainActor @Observable
public final class MacSeasonalPreferences {
    public private(set) var isInSeason: Bool
    /// Out-of-season preview, offered only by builds that allow it (Debug).
    public private(set) var isPreviewing: Bool
    private var enabledEffects: Set<SeasonalEffect>
    private let allowsPreview: Bool
    private let defaults: UserDefaults
    private let now: () -> Date
    private static let previewKey = "seasonalDecoration.preview"
    private static let announcedKey = "seasonalDecoration.announcedSeason"
    private static let introducedKey = "seasonalDecoration.introducedSeason"
    private static let enabledSeasonKey = "seasonalDecoration.enabledSeason"

    public init(defaults: UserDefaults = .standard, allowsPreview: Bool = false, now: @escaping () -> Date = { .now }) {
        self.defaults = defaults
        self.allowsPreview = allowsPreview
        self.now = now
        isInSeason = SeasonalDecoration.isInSeason(on: now())
        isPreviewing = allowsPreview && defaults.bool(forKey: Self.previewKey)
        enabledEffects = Set(SeasonalEffect.allCases.filter { defaults.bool(forKey: Self.key(for: $0)) })
        expireChoicesOfAnEarlierSeason()
    }

    /// The effect switches are offered in season, or while previewing.
    public var isAvailable: Bool {
        isInSeason || isPreviewing
    }

    /// The preview switch is only useful when the calendar would otherwise hide the effects.
    public var canPreview: Bool {
        allowsPreview && !isInSeason
    }

    public var visibleEffects: Set<SeasonalEffect> {
        isAvailable ? enabledEffects : []
    }

    /// Stored choices, shown by the switches while the effects are available.
    public var selectedEffects: Set<SeasonalEffect> {
        enabledEffects
    }

    /// The current season while the user has not been told about it yet. Nothing to tell once an effect is on,
    /// and a preview is not a season.
    public var seasonToAnnounce: Int? {
        guard let season = SeasonalDecoration.season(on: now()), enabledEffects.isEmpty,
              defaults.integer(forKey: Self.announcedKey) != season else { return nil }
        return season
    }

    public func markAnnounced(season: Int) {
        defaults.set(season, forKey: Self.announcedKey)
    }

    /// The current season while the user has not answered its introduction yet. Unlike the notification, which
    /// is posted once and may be missed, the introduction stays pending until the user closes it.
    public var seasonToIntroduce: Int? {
        guard let season = SeasonalDecoration.season(on: now()), enabledEffects.isEmpty,
              defaults.integer(forKey: Self.introducedKey) != season else { return nil }
        return season
    }

    public func markIntroduced(season: Int) {
        defaults.set(season, forKey: Self.introducedKey)
    }

    public func refreshSeason() {
        let current = SeasonalDecoration.isInSeason(on: now())
        if isInSeason != current { isInSeason = current }
        expireChoicesOfAnEarlierSeason()
    }

    /// A season's choices end with it: the effects are hidden once it is over, and the next season starts with
    /// both switches off. Choices are only dropped when a different season has begun, so a clock or time zone
    /// change that briefly leaves the season does not lose them.
    private func expireChoicesOfAnEarlierSeason() {
        guard let season = SeasonalDecoration.season(on: now()),
              let chosen = defaults.object(forKey: Self.enabledSeasonKey) as? Int, chosen != season else { return }
        for effect in enabledEffects { defaults.set(false, forKey: Self.key(for: effect)) }
        if !enabledEffects.isEmpty { enabledEffects = [] }
        defaults.removeObject(forKey: Self.enabledSeasonKey)
    }

    public func setPreviewing(_ previewing: Bool) {
        guard allowsPreview, isPreviewing != previewing else { return }
        isPreviewing = previewing
        defaults.set(previewing, forKey: Self.previewKey)
    }

    public func setEnabled(_ enabled: Bool, for effect: SeasonalEffect) {
        refreshSeason()
        guard isAvailable else { return }
        if enabled {
            enabledEffects.insert(effect)
            // Remember which season the choice belongs to; a preview outside any season leaves no mark.
            if let season = SeasonalDecoration.season(on: now()) { defaults.set(season, forKey: Self.enabledSeasonKey) }
        } else {
            enabledEffects.remove(effect)
        }
        defaults.set(enabled, forKey: Self.key(for: effect))
    }

    private static func key(for effect: SeasonalEffect) -> String {
        "seasonalDecoration." + effect.rawValue
    }
}
