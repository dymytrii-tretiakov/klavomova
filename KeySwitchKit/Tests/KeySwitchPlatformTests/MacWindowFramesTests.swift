import AppKit
import Testing
@testable import KeySwitchPlatform

struct MacWindowFramesTests {
    private func window(_ number: Int, layer: Int = 0, alpha: Double = 1, _ rect: CGRect) -> [String: Any] {
        [
            kCGWindowNumber as String: number,
            kCGWindowLayer as String: layer,
            kCGWindowAlpha as String: alpha,
            kCGWindowBounds as String: rect.dictionaryRepresentation as NSDictionary,
        ]
    }

    @Test func keepsOrdinaryWindowsInOrderAndFlipsThemToAppKitCoordinates() {
        let entries = MacWindowFrames.entries(from: [
            window(7, CGRect(x: 100, y: 50, width: 800, height: 600)),
            window(3, layer: 25, CGRect(x: 0, y: 0, width: 1512, height: 37)),
            window(9, alpha: 0, CGRect(x: 10, y: 10, width: 500, height: 500)),
            window(4, CGRect(x: 20, y: 20, width: 30, height: 30)),
            // On a display above the primary one.
            window(12, CGRect(x: -200, y: -900, width: 640, height: 480)),
        ], primaryHeight: 982)

        #expect(entries == [
            MacWindowFrames.Entry(number: 7, frame: CGRect(x: 100, y: 332, width: 800, height: 600)),
            MacWindowFrames.Entry(number: 12, frame: CGRect(x: -200, y: 1402, width: 640, height: 480)),
        ])
    }

    @Test func ignoresEntriesWithoutBounds() {
        #expect(MacWindowFrames.entries(from: [[kCGWindowNumber as String: 1, kCGWindowLayer as String: 0]], primaryHeight: 900).isEmpty)
    }
}
