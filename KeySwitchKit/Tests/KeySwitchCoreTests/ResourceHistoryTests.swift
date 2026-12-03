import KeySwitchCore
import Testing

@Test
func historyDropsDataOlderThanFiveMinutesAndKeepsActualTimestamps() {
    let initial = ContinuousClock.now
    var history = ResourceHistory()
    history.add(at: initial, cpu: 0.1, ram: 0.6)
    history.add(at: initial.advanced(by: .seconds(1)), cpu: 0.2, ram: 0.6)
    history.add(at: initial.advanced(by: .seconds(3)), cpu: 0.3, ram: 0.6)
    let end = initial.advanced(by: .seconds(301))
    history.add(at: end, cpu: 0.4, ram: 0.6)

    let segments = history.segments(for: .cpu, endingAt: end)
    #expect(segments.map { $0.map(\.fraction) } == [[0.2, 0.3], [0.4]])
    #expect(segments.first?.first?.time == 0)
    #expect(segments.last?.last?.time == 1)
    #expect(history.segments(for: .ssd, endingAt: end).isEmpty)
}

@Test
func historyKeepsIndependentGapsForMissingSamplesAndSleep() {
    let start = ContinuousClock.now
    var history = ResourceHistory()
    history.add(at: start, cpu: 0.2, ram: 0.6)
    history.add(at: start.advanced(by: .seconds(2)), cpu: nil, ram: 0.7)
    history.add(at: start.advanced(by: .seconds(4)), cpu: 0.4, ram: 0.8)
    let afterSleep = start.advanced(by: .seconds(20))
    history.add(at: afterSleep, cpu: 0.5, ram: 0.9)

    #expect(history.segments(for: .cpu, endingAt: afterSleep).map(\.count) == [1, 1, 1])
    #expect(history.segments(for: .ram, endingAt: afterSleep).map(\.count) == [3, 1])
}
