import AppKit
import Carbon
import Foundation
import KeySwitchCore
import KeySwitchPlatform
import Testing

@MainActor
@Test
func pauseAndTheLastRegisteredShortcutAreRestoredFromPreferences() throws {
    let domain = "app.layoutflip.tests.keyboard." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let settings = MacLayoutKeyboardPreferences(defaults: defaults)
    let alternate = LayoutHotKey(keyCode: 41, modifiers: [.option, .command])

    #expect(settings.hotKey == MacLayoutHotKey.defaultShortcut)
    #expect(!settings.isPaused)
    settings.saveRegisteredHotKey(alternate)
    settings.setPaused(true)

    let reopened = MacLayoutKeyboardPreferences(defaults: defaults)
    #expect(reopened.hotKey == alternate)
    #expect(reopened.isPaused)
    reopened.saveRegisteredHotKey(.init(keyCode: 41, modifiers: [.shift]))
    reopened.setPaused(false)
    #expect(MacLayoutKeyboardPreferences(defaults: defaults).hotKey == alternate)
    #expect(!MacLayoutKeyboardPreferences(defaults: defaults).isPaused)
}

@MainActor
@Test
func automaticReplacementDefaultsToOffAndPersistsBothStates() throws {
    let domain = "app.layoutflip.tests.keyboard." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let settings = MacLayoutKeyboardPreferences(defaults: defaults)

    #expect(!settings.isAutomaticReplacementEnabled)
    settings.setAutomaticReplacementEnabled(true)
    let reopened = MacLayoutKeyboardPreferences(defaults: defaults)
    #expect(reopened.isAutomaticReplacementEnabled)
    reopened.setAutomaticReplacementEnabled(false)
    #expect(!MacLayoutKeyboardPreferences(defaults: defaults).isAutomaticReplacementEnabled)
}

@MainActor
@Test
func invalidShortcutIsRejectedBeforeRegisteringWithTheSystem() {
    let registrar = MacLayoutHotKey {}
    defer { registrar.stop() }
    #expect(throws: MacLayoutHotKeyError.invalid) {
        try registrar.register(.init(keyCode: 40, modifiers: [.shift]))
    }
    #expect(registrar.registeredShortcut == nil)
}

@Test
func panelMapsNavigationAndIgnoresModifiedActionsAndRepeatedConfirmation() {
    func key(_ code: Int, _ flags: NSEvent.ModifierFlags = [], repeating: Bool = false) -> MacLayoutPanelKey? {
        MacLayoutPanelKey(keyCode: UInt16(code), modifiers: flags, isRepeat: repeating)
    }

    #expect(key(kVK_Tab) == .move(backward: false))
    #expect(key(kVK_Tab, .shift) == .move(backward: true))
    #expect(key(kVK_UpArrow, .function) == .move(backward: true))
    #expect(key(kVK_DownArrow, .function) == .move(backward: false))
    #expect(key(kVK_Return) == .activate)
    #expect(key(kVK_Return, repeating: true) == .ignoreRepeat)
    #expect(key(kVK_Escape) == .dismiss)
    #expect(key(kVK_Return, .command) == nil)
    #expect(key(kVK_Tab, .control) == nil)
    #expect(key(kVK_ANSI_K) == nil)
}
