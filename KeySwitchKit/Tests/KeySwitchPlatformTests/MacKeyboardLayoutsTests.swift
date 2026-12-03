import Carbon
import KeySwitchCore
@testable import KeySwitchPlatform
import Testing

@MainActor
@Test(arguments: [MacKeyboardLayout.abc, .us], [false, true])
func englishToUkrainianWithSystemLayouts(layout: MacKeyboardLayout, shifted: Bool) throws {
    let layouts = try #require(MacKeyboardLayouts())
    let keys = [kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_B, kVK_ANSI_D, kVK_ANSI_S, kVK_ANSI_N]
    let candidate = try replay(keys, layout: layout, using: layouts, shifted: shifted)
    #expect(candidate.typed == (shifted ? "GHBDSN" : "ghbdsn"))
    #expect(candidate.alternate == (shifted ? "ПРИВІТ" : "привіт"))
}

@MainActor
@Test
func ukrainianToABCWithSystemLayouts() throws {
    let layouts = try #require(MacKeyboardLayouts())
    let keys = [kVK_ANSI_H, kVK_ANSI_E, kVK_ANSI_L, kVK_ANSI_L, kVK_ANSI_O]
    let candidate = try replay(keys, layout: .ukrainian, using: layouts, shifted: false)
    #expect(candidate.typed == "руддщ")
    #expect(candidate.alternate == "hello")
}

private func replay(
    _ keys: [Int], layout: MacKeyboardLayout, using layouts: MacKeyboardLayouts, shifted: Bool
) throws -> LayoutCandidate {
    var buffer = LayoutInputBuffer()
    for key in keys {
        let characters = try #require(layouts.characters(
            for: UInt16(key), in: layout, keyboardType: 40, shifted: shifted, capsLocked: false
        ))
        buffer.append(typed: characters.typed, alternate: characters.alternate)
    }
    let result = buffer.finishWord()
    return try #require(result)
}

@MainActor
@Test
func manualSelectionConversionPreservesCaseAndWhitespaceAndRejectsMixedScripts() throws {
    let layouts = try #require(MacKeyboardLayouts())
    #expect(layouts.convertSelection("Ghbdsn\n CBsn  123 🙂", from: .us, keyboardType: 40) == "Привіт\n СИіт  123 🙂")
    #expect(layouts.convertSelection("Руддщ\tруддщ", from: .ukrainian, keyboardType: 40) == "Hello\thello")
    #expect(layouts.convertSelection("ghbdsn привіт", from: .us, keyboardType: 40) == nil)
    let shifted = try #require(layouts.characters(
        for: UInt16(kVK_ANSI_4), in: .us, keyboardType: 40, shifted: true, capsLocked: false
    ))
    #expect(layouts.convertSelection(String(shifted.typed), from: .us, keyboardType: 40) == String(shifted.alternate))
}
