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

    public init(defaults: UserDefaults = .standard, allowsPreview: Bool = false, now: @escaping () -> Date = { .now }) {
        self.defaults = defaults
        self.allowsPreview = allowsPreview
        self.now = now
        isInSeason = SeasonalDecoration.isInSeason(on: now())
        isPreviewing = allowsPreview && defaults.bool(forKey: Self.previewKey)
        enabledEffects = Set(SeasonalEffect.allCases.filter { defaults.bool(forKey: Self.key(for: $0)) })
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

    public func refreshSeason() {
        let current = SeasonalDecoration.isInSeason(on: now())
        if isInSeason != current { isInSeason = current }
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
        } else {
            enabledEffects.remove(effect)
        }
        defaults.set(enabled, forKey: Self.key(for: effect))
    }

    private static func key(for effect: SeasonalEffect) -> String {
        "seasonalDecoration." + effect.rawValue
    }
}
