/// Rows of the menu bar panel, in keyboard order.
public enum StatusMenuItem: Hashable, Sendable {
    case toggleCorrection, setUpAccess
    case layout(LayoutLanguage)
    case actions, cleaning, resources
    case seasonPreview, seasonal(SeasonalEffect)
    case settings, quit
}

public struct StatusMenu: Equatable, Sendable {
    public let items: [StatusMenuItem]
    public private(set) var selected: StatusMenuItem?

    public init(access: InputAccess, seasonalEffects: Bool = false, seasonPreview: Bool = false) {
        var items: [StatusMenuItem] = access.isReady
            ? [.toggleCorrection, .layout(.english), .layout(.ukrainian)]
            : [.setUpAccess]
        items += [.actions, .cleaning, .resources]
        if seasonPreview { items.append(.seasonPreview) }
        if seasonalEffects { items += [.seasonal(.garland), .seasonal(.snow)] }
        items += [.settings, .quit]
        self.items = items
    }

    /// Moves the highlight like a system menu: the first key press lands on an edge, then it wraps.
    public mutating func move(backward: Bool) {
        guard let current = selected, let index = items.firstIndex(of: current) else {
            selected = backward ? items.last : items.first
            return
        }
        selected = items[(index + (backward ? items.count - 1 : 1)) % items.count]
    }

    public mutating func select(_ item: StatusMenuItem?) {
        guard let item else {
            selected = nil
            return
        }
        if items.contains(item) { selected = item }
    }

    /// Carries the highlight over when the available rows change.
    public func keepingSelection(of previous: StatusMenu) -> StatusMenu {
        var menu = self
        menu.select(previous.selected)
        return menu
    }
}
