import Foundation
import KeySwitchCore
import Observation

@Observable @MainActor
public final class MacLayoutApplicationProfiles {
    private let defaults: UserDefaults
    private static let key = "layoutApplicationProfiles"
    private var byIdentifier: [String: LayoutApplicationProfile]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        byIdentifier = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([String: LayoutApplicationProfile].self, from: $0)
        } ?? [:]
    }

    public var entries: [LayoutApplicationProfile] {
        byIdentifier.values.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    public func profile(for bundleIdentifier: String) -> LayoutApplicationProfile? {
        byIdentifier[bundleIdentifier]
    }

    public func mode(for bundleIdentifier: String?) -> LayoutCorrectionMode {
        guard let bundleIdentifier else { return .automatic }
        return byIdentifier[bundleIdentifier]?.mode ?? .automatic
    }

    public func save(_ profile: LayoutApplicationProfile) {
        byIdentifier[profile.id] = profile
        persist()
    }

    public func remove(_ bundleIdentifier: String) {
        byIdentifier.removeValue(forKey: bundleIdentifier)
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(byIdentifier) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
