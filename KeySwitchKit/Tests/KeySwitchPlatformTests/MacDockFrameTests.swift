import AppKit
import Testing
@testable import KeySwitchPlatform

struct MacDockFrameTests {
    @Test func flipsTheListFrameToAppKitCoordinates() {
        // A Dock at the bottom of a 1728 x 1117 display: 78 pt tall, reaching the bottom edge.
        let bottom = MacDockFrame.platter(
            list: CGRect(x: 410, y: 1039, width: 908, height: 78), items: [], primaryHeight: 1117
        )
        #expect(bottom == CGRect(x: 410, y: 0, width: 908, height: 78))
        // A Dock on the left of a display above the primary one.
        let side = MacDockFrame.platter(
            list: CGRect(x: -467, y: -900, width: 76, height: 520), items: [], primaryHeight: 1117
        )
        #expect(side == CGRect(x: -467, y: 1497, width: 76, height: 520))
    }

    @Test func takesThePlattersShortSideFromAnItem() {
        // Read from a real Dock at the bottom of a 1728 x 1117 display: the list sits 5 pt above its items, and the
        // glass is where the items are.
        let list = CGRect(x: 208, y: 1029, width: 1312, height: 78)
        let first = CGRect(x: 216.1, y: 1034, width: 62, height: 78)
        let last = CGRect(x: 1449.9, y: 1034, width: 62, height: 78)
        #expect(
            MacDockFrame.platter(list: list, items: [first, last], primaryHeight: 1117)
                == CGRect(x: 208, y: 5, width: 1312, height: 78)
        )
        // A magnified item is taller than the platter and is passed over for the one at rest.
        let magnified = CGRect(x: 200, y: 990, width: 110, height: 122)
        #expect(
            MacDockFrame.platter(list: list, items: [magnified, last], primaryHeight: 1117)
                == CGRect(x: 208, y: 5, width: 1312, height: 78)
        )
    }

    @Test func takesASideDocksWidthFromAnItem() {
        let list = CGRect(x: 10, y: 300, width: 78, height: 520)
        let item = CGRect(x: 5, y: 308, width: 78, height: 62)
        #expect(
            MacDockFrame.platter(list: list, items: [item], primaryHeight: 1117)
                == CGRect(x: 5, y: 297, width: 78, height: 520)
        )
    }

    @Test func rejectsFramesThatCannotBeADock() {
        #expect(MacDockFrame.platter(list: .zero, items: [], primaryHeight: 1117) == nil)
        #expect(
            MacDockFrame.platter(list: CGRect(x: 0, y: 0, width: 600, height: 4), items: [], primaryHeight: 1117) == nil
        )
        #expect(
            MacDockFrame.platter(list: CGRect(x: 0, y: 0, width: 600, height: 70), items: [], primaryHeight: 0) == nil
        )
    }
}
