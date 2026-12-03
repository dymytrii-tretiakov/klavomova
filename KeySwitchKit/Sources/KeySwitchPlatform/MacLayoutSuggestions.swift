import CoreGraphics
import Foundation
import KeySwitchCore
import Observation

@Observable @MainActor
public final class MacLayoutExceptions {
    public private(set) var entries: [LayoutException]
    private var membership: Set<LayoutException>
    private let defaults: UserDefaults
    private static let key = "layoutExceptions"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let decoded = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([LayoutException].self, from: $0)
        } ?? []
        let loaded = Set(decoded)
        membership = loaded
        entries = loaded.sorted(by: Self.ordered)
    }

    public func contains(_ entry: LayoutException) -> Bool {
        membership.contains(entry)
    }

    public func remember(_ entry: LayoutException) {
        _ = importEntries([entry])
    }

    public func importEntries(_ incoming: [LayoutException]) -> Int {
        let added = Set(incoming).subtracting(membership)
        guard !added.isEmpty else { return 0 }
        save(membership.union(added))
        return added.count
    }

    public func remove(_ entry: LayoutException) {
        save(membership.subtracting([entry]))
    }

    private func save(_ updated: Set<LayoutException>) {
        let ordered = updated.sorted(by: Self.ordered)
        guard let data = try? JSONEncoder().encode(ordered) else { return }
        defaults.set(data, forKey: Self.key)
        membership = updated
        entries = ordered
    }

    private nonisolated static func ordered(_ left: LayoutException, _ right: LayoutException) -> Bool {
        if left.word != right.word { return left.word < right.word }
        return left.language.rawValue < right.language.rawValue
    }
}

public struct MacLayoutSuggestion: Sendable, Identifiable {
    public let id: UUID
    public let candidate: LayoutCandidate
    public let wordBounds: CGRect?
    public let caretBounds: CGRect?
}

public enum MacSuggestionPlacement {
    public static func frame(
        anchor: CGRect, size: CGSize, visibleFrame: CGRect, preferBelow: Bool = false
    ) -> CGRect? {
        guard size.width > 0, size.height > 0,
              size.width <= visibleFrame.width, size.height <= visibleFrame.height else { return nil }
        let gap: CGFloat = 6
        let above = anchor.maxY + gap
        let below = anchor.minY - size.height - gap
        let positions = preferBelow ? [below, above] : [above, below]
        guard let y = positions.first(where: { $0 >= visibleFrame.minY && $0 + size.height <= visibleFrame.maxY }) else {
            return nil
        }
        let x = max(visibleFrame.minX, min(anchor.midX - size.width / 2, visibleFrame.maxX - size.width))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    public static func appKitRect(_ quartzRect: CGRect, primaryScreenTop: CGFloat) -> CGRect {
        CGRect(
            x: quartzRect.minX, y: primaryScreenTop - quartzRect.maxY,
            width: quartzRect.width, height: quartzRect.height
        )
    }
}
