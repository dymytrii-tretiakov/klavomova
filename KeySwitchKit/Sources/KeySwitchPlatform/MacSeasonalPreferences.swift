import Foundation
import KeySwitchCore
import Observation

@MainActor @Observable
public final class MacSeasonalPreferences {
    public private(set) var isInSeason: Bool
    private var enabledEffects: Set<SeasonalEffect>
    private let defaults: UserDefaults
    private let now: () -> Date

    public init(defaults: UserDefaults = .standard, now: @escaping () -> Date = { .now }) {
        self.defaults = defaults
        self.now = now
        isInSeason = SeasonalDecoration.isInSeason(on: now())
        enabledEffects = Set(SeasonalEffect.allCases.filter { defaults.bool(forKey: Self.key(for: $0)) })
    }

    public var visibleEffects: Set<SeasonalEffect> {
        isInSeason ? enabledEffects : []
    }

    public func refreshSeason() {
        let current = SeasonalDecoration.isInSeason(on: now())
        if isInSeason != current { isInSeason = current }
    }

    public func setEnabled(_ enabled: Bool, for effect: SeasonalEffect) {
        refreshSeason()
        guard isInSeason else { return }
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
