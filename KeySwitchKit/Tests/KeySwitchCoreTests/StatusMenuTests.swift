import KeySwitchCore
import Testing

@Test
func statusMenuOffersLayoutsOnlyWithAccess() {
    let ready = StatusMenu(access: InputAccess(canMonitorInput: true, canUseAccessibility: true))
    #expect(ready.items == [
        .toggleCorrection, .layout(.english), .layout(.ukrainian), .actions, .cleaning, .resources, .settings, .quit,
    ])
    let blocked = StatusMenu(access: InputAccess(canMonitorInput: true, canUseAccessibility: false))
    #expect(blocked.items == [.setUpAccess, .actions, .cleaning, .resources, .settings, .quit])
}

@Test
func statusIconShowsTheMostBlockingState() {
    let ready = InputAccess(canMonitorInput: true, canUseAccessibility: true)
    let blocked = InputAccess(canMonitorInput: true, canUseAccessibility: false)
    #expect(StatusIcon(access: ready, isPaused: false, hasSuggestion: false) == .idle)
    #expect(StatusIcon(access: ready, isPaused: false, hasSuggestion: true) == .suggestion)
    #expect(StatusIcon(access: ready, isPaused: true, hasSuggestion: true) == .paused)
    #expect(StatusIcon(access: blocked, isPaused: true, hasSuggestion: true) == .accessRequired)
}

@Test
func statusMenuListsSeasonalRowsBeforeSettings() {
    let access = InputAccess(canMonitorInput: false, canUseAccessibility: false)
    #expect(StatusMenu(access: access, seasonalEffects: true, seasonPreview: true).items == [
        .setUpAccess, .actions, .cleaning, .resources, .seasonPreview, .seasonal(.garland), .seasonal(.snow),
        .settings, .quit,
    ])
    #expect(!StatusMenu(access: access, seasonPreview: true).items.contains(.seasonal(.snow)))
}

@Test
func statusMenuHighlightStartsAtAnEdgeWrapsAndSurvivesRebuilds() {
    let access = InputAccess(canMonitorInput: true, canUseAccessibility: true)
    var menu = StatusMenu(access: access)
    #expect(menu.selected == nil)
    menu.move(backward: true)
    #expect(menu.selected == .quit)
    menu.move(backward: false)
    #expect(menu.selected == .toggleCorrection)
    menu.select(.cleaning)
    menu.select(.seasonal(.snow))
    #expect(menu.selected == .cleaning)

    let rebuilt = StatusMenu(access: access, seasonalEffects: true).keepingSelection(of: menu)
    #expect(rebuilt.selected == .cleaning)
    let withoutAccess = StatusMenu(access: InputAccess(canMonitorInput: false, canUseAccessibility: true))
    menu.select(.layout(.english))
    #expect(withoutAccess.keepingSelection(of: menu).selected == nil)
    menu.select(nil)
    #expect(menu.selected == nil)
}

@Test
func hoveringAnActionMovesTheKeyboardSelection() {
    var menu = LayoutKeyboardMenu(hasSuggestion: true)
    menu.select(.remember)
    #expect(menu.selected == .remember)
    menu.select(.settings)
    #expect(menu.selected == .remember)
}
