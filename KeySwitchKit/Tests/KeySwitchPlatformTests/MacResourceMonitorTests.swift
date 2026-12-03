import Foundation
import KeySwitchCore
@testable import KeySwitchPlatform
import Testing

@MainActor
@Test(arguments: Array(0..<8))
func resourcePreferencesRestoreEachIndicatorIndependently(mask: Int) throws {
    let suite = "LayoutFlipTests.ResourceIndicators.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let monitor = MacResourceMonitor(defaults: defaults)
    #expect(monitor.enabled == Set(ResourceIndicator.allCases))
    var expected: Set<ResourceIndicator> = []
    for (index, indicator) in ResourceIndicator.allCases.enumerated() {
        let enabled = (mask & (1 << index)) != 0
        if enabled { expected.insert(indicator) }
        monitor.setEnabled(enabled, for: indicator)
    }

    #expect(monitor.enabled == expected)
    let relaunched = MacResourceMonitor(defaults: defaults)
    #expect(relaunched.enabled == expected)

    for indicator in ResourceIndicator.allCases {
        let wasEnabled = relaunched.enabled.contains(indicator)
        let others = relaunched.enabled.subtracting([indicator])
        relaunched.setEnabled(!wasEnabled, for: indicator)
        #expect(relaunched.enabled.contains(indicator) != wasEnabled)
        #expect(relaunched.enabled.subtracting([indicator]) == others)
    }
}

@Test
func diskRatesRejectResetDriverChangeAndStaleBaselines() throws {
    let first = DiskIOCounters(driver: 1, readBytes: 100, writtenBytes: 200)
    let next = DiskIOCounters(driver: 1, readBytes: 160, writtenBytes: 300)
    let rate = try #require(next.rates(since: first, elapsed: .seconds(2)))
    #expect(rate.readBytesPerSecond == 30)
    #expect(rate.writtenBytesPerSecond == 50)
    #expect(next.rates(since: first, elapsed: .zero) == nil)
    #expect(next.rates(since: first, elapsed: .seconds(6)) == nil)
    #expect(first.rates(since: next, elapsed: .seconds(2)) == nil)
    let other = DiskIOCounters(driver: 2, readBytes: 160, writtenBytes: 300)
    #expect(other.rates(since: first, elapsed: .seconds(2)) == nil)
}
