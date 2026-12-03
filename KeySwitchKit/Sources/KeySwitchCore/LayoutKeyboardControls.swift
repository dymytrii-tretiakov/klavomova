public struct LayoutHotKey: Codable, Equatable, Sendable {
    public struct Modifiers: OptionSet, Codable, Sendable {
        public let rawValue: UInt8

        public init(rawValue: UInt8) {
            self.rawValue = rawValue
        }

        public static let control = Self(rawValue: 1 << 0)
        public static let option = Self(rawValue: 1 << 1)
        public static let shift = Self(rawValue: 1 << 2)
        public static let command = Self(rawValue: 1 << 3)

        fileprivate static let supported: Self = [.control, .option, .shift, .command]
        fileprivate static let required: Self = [.control, .option, .command]
    }

    public let keyCode: UInt16
    public let modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var isValid: Bool {
        keyCode < 128
            && modifiers.subtracting(.supported).isEmpty
            && !modifiers.intersection(.required).isEmpty
    }
}

public enum LayoutKeyboardAction: String, Equatable, Identifiable, Sendable {
    case replace, keep, remember
    case switchLayout, correctSelection, undoCorrection, cleaning, resources, togglePause, settings

    public var id: Self { self }

    public var suggestionAction: LayoutSuggestionAction? {
        switch self {
        case .replace: .replace
        case .keep: .keep
        case .remember: .remember
        case .switchLayout, .correctSelection, .undoCorrection, .cleaning, .resources, .togglePause, .settings: nil
        }
    }
}

public struct LayoutKeyboardMenu: Sendable {
    public let actions: [LayoutKeyboardAction]
    public private(set) var selectedIndex = 0

    public init(hasSuggestion: Bool, canCorrectSelection: Bool = false, hasLastCorrection: Bool = false) {
        var available: [LayoutKeyboardAction] = hasSuggestion ? [.replace, .keep, .remember] : [.switchLayout]
        if canCorrectSelection { available.append(.correctSelection) }
        if hasLastCorrection { available.append(.undoCorrection) }
        available += [.cleaning, .resources]
        if !hasSuggestion { available += [.togglePause, .settings] }
        actions = available
    }

    public var selected: LayoutKeyboardAction { actions[selectedIndex] }

    public mutating func move(backward: Bool) {
        selectedIndex = (selectedIndex + (backward ? actions.count - 1 : 1)) % actions.count
    }

    public mutating func select(_ action: LayoutKeyboardAction) {
        if let index = actions.firstIndex(of: action) { selectedIndex = index }
    }
}

public enum LayoutSettingsControl: Hashable, Sendable {
    case inputMonitoring, accessibility, refreshAccess, recordHotKey, togglePause, toggleAutomaticReplacement
    case addApplicationProfile, editApplicationProfile(String), importExceptions
    case removeException(LayoutException)

    public static func order(
        access: InputAccess, exceptions: [LayoutException], profiles: [LayoutApplicationProfile] = []
    ) -> [Self] {
        var controls: [Self] = []
        if !access.canMonitorInput { controls.append(.inputMonitoring) }
        if !access.canUseAccessibility { controls.append(.accessibility) }
        controls += [.refreshAccess, .recordHotKey, .togglePause, .toggleAutomaticReplacement]
        controls.append(.addApplicationProfile)
        controls.append(contentsOf: profiles.map { .editApplicationProfile($0.id) })
        controls.append(.importExceptions)
        controls.append(contentsOf: exceptions.map(Self.removeException))
        return controls
    }
}
