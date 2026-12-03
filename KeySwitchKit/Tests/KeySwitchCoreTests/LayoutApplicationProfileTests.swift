import KeySwitchCore
import Testing

@Test(arguments: [false, true])
func applicationModeControlsDelivery(automaticEnabled: Bool) {
    #expect(LayoutAction.keep.delivery(automaticReplacementEnabled: automaticEnabled, mode: .suggestionsOnly) == .none)
    #expect(LayoutAction.suggest.delivery(automaticReplacementEnabled: automaticEnabled, mode: .suggestionsOnly) == .suggestion)
    #expect(LayoutAction.replace.delivery(automaticReplacementEnabled: automaticEnabled, mode: .suggestionsOnly) == .suggestion)
    #expect(LayoutAction.suggest.delivery(automaticReplacementEnabled: automaticEnabled, mode: .disabled) == .none)
    #expect(LayoutAction.replace.delivery(automaticReplacementEnabled: automaticEnabled, mode: .disabled) == .none)
    #expect(LayoutAction.replace.delivery(automaticReplacementEnabled: automaticEnabled, mode: .automatic)
        == (automaticEnabled ? .automaticReplacement : .none))
}
