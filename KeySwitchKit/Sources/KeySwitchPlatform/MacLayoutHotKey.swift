import AppKit
import Carbon
import KeySwitchCore
import Observation

@Observable @MainActor
public final class MacLayoutKeyboardPreferences {
    public private(set) var hotKey: LayoutHotKey
    public private(set) var isPaused: Bool
    public private(set) var isAutomaticReplacementEnabled: Bool
    private let defaults: UserDefaults
    private static let hotKeyKey = "layoutActionHotKey"
    private static let pauseKey = "layoutCorrectionPaused"
    private static let automaticReplacementKey = "layoutAutomaticReplacementEnabled"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.hotKeyKey).flatMap {
            try? JSONDecoder().decode(LayoutHotKey.self, from: $0)
        }
        hotKey = saved.flatMap { $0.isValid ? $0 : nil } ?? MacLayoutHotKey.defaultShortcut
        isPaused = defaults.bool(forKey: Self.pauseKey)
        isAutomaticReplacementEnabled = defaults.bool(forKey: Self.automaticReplacementKey)
    }

    public func saveRegisteredHotKey(_ shortcut: LayoutHotKey) {
        guard shortcut.isValid, let data = try? JSONEncoder().encode(shortcut) else { return }
        defaults.set(data, forKey: Self.hotKeyKey)
        hotKey = shortcut
    }

    public func setPaused(_ paused: Bool) {
        defaults.set(paused, forKey: Self.pauseKey)
        isPaused = paused
    }

    public func setAutomaticReplacementEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.automaticReplacementKey)
        isAutomaticReplacementEnabled = enabled
    }
}

public enum MacLayoutHotKeyError: Error, Equatable {
    case invalid
    case unavailable(OSStatus)
}

@MainActor
public final class MacLayoutHotKey {
    public static let defaultShortcut = LayoutHotKey(
        keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .shift, .command]
    )

    public private(set) var registeredShortcut: LayoutHotKey?
    private let onPress: () -> Void
    private var handler: EventHandlerRef?
    private var reference: EventHotKeyRef?
    private static var nextIdentifier: UInt32 = 0
    private var registeredIdentifier: UInt32 = 0
    private var isPressed = false
    private static let signature: OSType = 0x4B4C564D // KLVM

    public init(onPress: @escaping () -> Void) {
        self.onPress = onPress
    }

    public func register(_ shortcut: LayoutHotKey) throws(MacLayoutHotKeyError) {
        guard shortcut.isValid else { throw .invalid }
        guard registeredShortcut != shortcut else { return }
        try installHandlerIfNeeded()

        Self.nextIdentifier &+= 1
        let identifier = EventHotKeyID(signature: Self.signature, id: Self.nextIdentifier)
        var newReference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode), carbonModifiers(shortcut.modifiers), identifier,
            GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &newReference
        )
        guard status == noErr, let newReference else { throw .unavailable(status) }

        if let reference {
            let removal = UnregisterEventHotKey(reference)
            if removal != noErr {
                UnregisterEventHotKey(newReference)
                throw .unavailable(removal)
            }
        }
        reference = newReference
        registeredIdentifier = identifier.id
        registeredShortcut = shortcut
        isPressed = false
    }

    public func stop() {
        if let reference { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
        reference = nil
        handler = nil
        registeredShortcut = nil
        isPressed = false
    }

    public func matches(keyCode: UInt16, flags: CGEventFlags) -> Bool {
        return registeredShortcut == LayoutHotKey(keyCode: keyCode, modifiers: Self.modifiers(flags))
    }

    public static func shortcut(for event: NSEvent) -> LayoutHotKey? {
        let flags = event.modifierFlags
        var modifiers: LayoutHotKey.Modifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        let shortcut = LayoutHotKey(keyCode: event.keyCode, modifiers: modifiers)
        return shortcut.isValid ? shortcut : nil
    }

    public static func title(for shortcut: LayoutHotKey) -> String {
        var title = ""
        if shortcut.modifiers.contains(.control) { title += "⌃" }
        if shortcut.modifiers.contains(.option) { title += "⌥" }
        if shortcut.modifiers.contains(.shift) { title += "⇧" }
        if shortcut.modifiers.contains(.command) { title += "⌘" }
        return title + MacKeyboardLayouts.keyLabel(shortcut.keyCode)
    }

    private func installHandlerIfNeeded() throws(MacLayoutHotKeyError) {
        guard handler == nil else { return }
        var events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let result = InstallEventHandler(
            GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                let listener = Unmanaged<MacLayoutHotKey>.fromOpaque(context).takeUnretainedValue()
                return MainActor.assumeIsolated { listener.receive(event) }
            },
            events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        guard result == noErr else { throw .unavailable(result) }
    }

    private func receive(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        let result = GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &id
        )
        guard result == noErr, id.signature == Self.signature, id.id == registeredIdentifier else {
            return OSStatus(eventNotHandledErr)
        }
        switch Int(GetEventKind(event)) {
        case kEventHotKeyPressed:
            if !isPressed {
                isPressed = true
                onPress()
            }
        case kEventHotKeyReleased:
            isPressed = false
        default:
            return OSStatus(eventNotHandledErr)
        }
        return noErr
    }

    private func carbonModifiers(_ modifiers: LayoutHotKey.Modifiers) -> UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }

    private static func modifiers(_ flags: CGEventFlags) -> LayoutHotKey.Modifiers {
        var modifiers: LayoutHotKey.Modifiers = []
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        return modifiers
    }
}
