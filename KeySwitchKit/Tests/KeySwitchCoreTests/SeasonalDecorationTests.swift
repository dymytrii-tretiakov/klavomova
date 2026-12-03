import Foundation
import Testing
@testable import KeySwitchCore

struct SeasonalDecorationTests {
    @Test(arguments: [
        ("2026-12-17T23:59:59Z", false),
        ("2026-12-18T00:00:00Z", true),
        ("2026-12-31T23:59:59Z", true),
        ("2027-01-01T00:00:00Z", true),
        ("2027-01-15T23:59:59Z", true),
        ("2027-01-16T00:00:00Z", false),
        ("2027-07-01T12:00:00Z", false),
    ])
    func inclusiveSeason(instant: String, expected: Bool) throws {
        let date = try Date(instant, strategy: .iso8601)
        #expect(SeasonalDecoration.isInSeason(on: date, in: .gmt) == expected)
    }

    @Test func localMidnightControlsTheBoundary() throws {
        let start = try Date("2026-12-17T22:00:00Z", strategy: .iso8601)
        let end = try Date("2027-01-15T22:00:00Z", strategy: .iso8601)
        let east = try #require(TimeZone(identifier: "Europe/Kyiv"))
        let west = try #require(TimeZone(identifier: "America/Los_Angeles"))

        #expect(SeasonalDecoration.isInSeason(on: start, in: east))
        #expect(!SeasonalDecoration.isInSeason(on: start, in: west))
        #expect(!SeasonalDecoration.isInSeason(on: end, in: east))
        #expect(SeasonalDecoration.isInSeason(on: end, in: west))
    }
}

@Test func aSeasonKeepsOneIdentityAcrossNewYear() throws {
    let december = try Date("2026-12-18T00:00:00Z", strategy: .iso8601)
    let january = try Date("2027-01-15T23:59:59Z", strategy: .iso8601)
    let february = try Date("2027-02-01T12:00:00Z", strategy: .iso8601)
    #expect(SeasonalDecoration.season(on: december, in: .gmt) == 2026)
    #expect(SeasonalDecoration.season(on: january, in: .gmt) == 2026)
    #expect(SeasonalDecoration.season(on: february, in: .gmt) == nil)
}
