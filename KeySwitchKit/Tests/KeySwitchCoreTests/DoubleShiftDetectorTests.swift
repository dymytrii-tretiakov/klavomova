@testable import KeySwitchCore
import Testing

private func tap(_ detector: inout DoubleShiftDetector, at time: Double, hold: Double = 0.08) -> Bool {
    _ = detector.shiftChanged(isDown: true, otherModifiers: false, at: time)
    return detector.shiftChanged(isDown: false, otherModifiers: false, at: time + hold)
}

@Test
func twoQuickTapsOfShiftFire() {
    var detector = DoubleShiftDetector()
    let r1 = tap(&detector, at: 1)
    #expect(!r1)
    let r2 = tap(&detector, at: 1.25)
    #expect(r2)
    // The pair is used up: a third tap starts over.
    let r3 = tap(&detector, at: 1.5)
    #expect(!r3)
}

@Test
func aSlowSecondTapStartsOver() {
    var detector = DoubleShiftDetector()
    let r4 = tap(&detector, at: 1)
    #expect(!r4)
    let r5 = tap(&detector, at: 1.6)
    #expect(!r5)
    let r6 = tap(&detector, at: 1.8)
    #expect(r6)
}

@Test
func holdingShiftIsNotATap() {
    var detector = DoubleShiftDetector()
    let r7 = tap(&detector, at: 1)
    #expect(!r7)
    let r8 = tap(&detector, at: 1.2, hold: 0.5)
    #expect(!r8)
}

@Test
func typingACapitalBetweenTapsDoesNotFire() {
    var detector = DoubleShiftDetector()
    let r9 = tap(&detector, at: 1)
    #expect(!r9)
    _ = detector.shiftChanged(isDown: true, otherModifiers: false, at: 1.2)
    detector.interrupt()
    let r10 = detector.shiftChanged(isDown: false, otherModifiers: false, at: 1.25)
    #expect(!r10)
    let r11 = tap(&detector, at: 1.3)
    #expect(!r11)
}

@Test
func anotherModifierCancelsTheTaps() {
    var detector = DoubleShiftDetector()
    let r12 = tap(&detector, at: 1)
    #expect(!r12)
    _ = detector.shiftChanged(isDown: true, otherModifiers: true, at: 1.2)
    let r13 = detector.shiftChanged(isDown: false, otherModifiers: false, at: 1.25)
    #expect(!r13)
}

@Test
func doubleShiftIsAValidShortcutWithoutAChord() {
    #expect(LayoutHotKey.doubleShift.isValid)
    #expect(!LayoutHotKey(keyCode: 40, modifiers: [.shift]).isValid)
}
