import KeySwitchCore
import Testing

@Test
func cleaningInputExpiresAtItsMonotonicDeadline() {
    var session = CleaningInputSession()
    let now = ContinuousClock.now
    let started = session.start(for: .seconds(30), at: now)
    #expect(started)
    #expect(!session.hasExpired(at: now.advanced(by: .seconds(29))))
    #expect(session.hasExpired(at: now.advanced(by: .seconds(30))))
    #expect(session.hasExpired(at: now.advanced(by: .seconds(31))))
}

@Test(arguments: [Duration.zero, .seconds(-1), .seconds(121)])
func unsupportedCleaningDurationDoesNotActivateInputSuppression(duration: Duration) {
    var session = CleaningInputSession()
    let started = session.start(for: duration, at: .now)
    #expect(!started)
    #expect(session.deadline == nil)
}

@Test
func cleaningInputDoesNotExtendARunningSessionAndCanRestartAfterEnding() {
    var session = CleaningInputSession()
    let now = ContinuousClock.now
    let started = session.start(for: .seconds(60), at: now)
    #expect(started)
    let firstDeadline = session.deadline
    let startedAgain = session.start(for: .seconds(120), at: now.advanced(by: .seconds(1)))
    #expect(!startedAgain)
    #expect(session.deadline == firstDeadline)
    let ended = session.end()
    let endedAgain = session.end()
    #expect(ended)
    #expect(!endedAgain)
    #expect(!session.hasExpired(at: now.advanced(by: .seconds(61))))
    let restarted = session.start(for: .seconds(120), at: now)
    #expect(restarted)
    #expect(session.deadline == now.advanced(by: .seconds(120)))
}
