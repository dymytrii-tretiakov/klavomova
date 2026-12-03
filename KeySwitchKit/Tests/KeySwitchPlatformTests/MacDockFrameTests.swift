import AppKit
import Testing
@testable import KeySwitchPlatform

struct MacDockFrameTests {
    @Test func flipsTheListFrameToAppKitCoordinates() {
        // A Dock at the bottom of a 1728 x 1117 display: 78 pt tall, reaching the bottom edge.
        let bottom = MacDockFrame.platter(list: CGRect(x: 410, y: 1039, width: 908, height: 78), primaryHeight: 1117)
        #expect(bottom == CGRect(x: 410, y: 0, width: 908, height: 78))
        // A Dock on the left of a display above the primary one.
        let side = MacDockFrame.platter(list: CGRect(x: -467, y: -900, width: 76, height: 520), primaryHeight: 1117)
        #expect(side == CGRect(x: -467, y: 1497, width: 76, height: 520))
    }

    @Test func rejectsFramesThatCannotBeADock() {
        #expect(MacDockFrame.platter(list: .zero, primaryHeight: 1117) == nil)
        #expect(MacDockFrame.platter(list: CGRect(x: 0, y: 0, width: 600, height: 4), primaryHeight: 1117) == nil)
        #expect(MacDockFrame.platter(list: CGRect(x: 0, y: 0, width: 600, height: 70), primaryHeight: 0) == nil)
    }
}
