import KeySwitchCore
import Testing

@Test
func actionSelectionWrapsInBothDirections() {
    var menu = LayoutKeyboardMenu(hasSuggestion: true)
    #expect(menu.selected == .replace)

    menu.move(backward: false)
    #expect(menu.selected == .keep)
    menu.move(backward: false)
    #expect(menu.selected == .remember)
    menu.move(backward: false)
    #expect(menu.selected == .cleaning)
    menu.move(backward: false)
    #expect(menu.selected == .resources)
    menu.move(backward: false)
    #expect(menu.selected == .replace)
    menu.move(backward: true)
    #expect(menu.selected == .resources)
}

@Test
func openingActionsWithoutASuggestionOffersLayoutCleaningResourcesPauseAndSettings() {
    var menu = LayoutKeyboardMenu(hasSuggestion: false)
    #expect(menu.actions == [.switchLayout, .cleaning, .resources, .togglePause, .settings])
    #expect(menu.selected == .switchLayout)
    menu.move(backward: true)
    #expect(menu.selected == .settings)
    #expect(menu.selected.suggestionAction == nil)
}

@Test
func settingsTabOrderIncludesOnlyApplicablePermissionsAndAllExceptions() {
    let access = InputAccess(canMonitorInput: true, canUseAccessibility: false)
    let exception = LayoutException(word: "API", language: .english)
    let profile = LayoutApplicationProfile(bundleIdentifier: "example.editor", name: "Editor", mode: .disabled)
    let order = LayoutSettingsControl.order(access: access, exceptions: [exception], profiles: [profile])
    #expect(order == [
        .accessibility, .refreshAccess, .recordHotKey, .togglePause, .toggleAutomaticReplacement, .addApplicationProfile,
        .editApplicationProfile(profile.id), .importExceptions, .removeException(exception),
    ])
}

@Test
func shortcutRequiresAControlOptionOrCommandModifier() {
    #expect(LayoutHotKey(keyCode: 40, modifiers: [.control, .shift, .command]).isValid)
    #expect(!LayoutHotKey(keyCode: 40, modifiers: []).isValid)
    #expect(!LayoutHotKey(keyCode: 40, modifiers: [.shift]).isValid)
    #expect(!LayoutHotKey(keyCode: 128, modifiers: [.command]).isValid)
    #expect(!LayoutHotKey(
        keyCode: 40, modifiers: LayoutHotKey.Modifiers(rawValue: 0b1_1000)
    ).isValid)
}

@Test
func explicitActionsAppearWhenASelectionOrUndoIsAvailable() {
    let menu = LayoutKeyboardMenu(hasSuggestion: false, canCorrectSelection: true, hasLastCorrection: true)
    #expect(menu.actions == [.switchLayout, .correctSelection, .undoCorrection, .cleaning, .resources, .togglePause, .settings])
    #expect(LayoutKeyboardMenu(hasSuggestion: true, hasLastCorrection: true).actions == [
        .replace, .keep, .remember, .undoCorrection, .cleaning, .resources
    ])
}
