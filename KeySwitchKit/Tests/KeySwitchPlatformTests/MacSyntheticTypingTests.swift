@testable import KeySwitchPlatform
import Testing

struct MacSyntheticTypingTests {
    @Test func shortTextFitsOneEvent() {
        #expect(MacSyntheticTyping.chunks(of: "привіт") == [Array("привіт".utf16)])
    }

    @Test func emptyTextHasNoEvents() {
        #expect(MacSyntheticTyping.chunks(of: "").isEmpty)
    }

    @Test func longTextIsSplitAtTheChunkLimit() {
        let text = String(repeating: "а", count: 45)
        let chunks = MacSyntheticTyping.chunks(of: text)
        #expect(chunks.map(\.count) == [20, 20, 5])
        #expect(chunks.flatMap { $0 } == Array(text.utf16))
    }

    @Test func aCharacterIsNeverCutBetweenEvents() {
        // Each emoji takes two UTF-16 units, so the 20-unit limit falls between characters, never inside one.
        let text = String(repeating: "a", count: 19) + "😀" + "b"
        let chunks = MacSyntheticTyping.chunks(of: text)
        #expect(chunks.map(\.count) == [19, 3])
        #expect(String(decoding: chunks[1], as: UTF16.self) == "😀b")
    }
}
