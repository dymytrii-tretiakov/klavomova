import AppKit
import Testing
@testable import KeySwitchUI

struct SeasonalMotionTests {
    @Test func movingThePointerExcitesNeighborsAndTheMotionDamps() {
        var garland = GarlandMotion()
        garland.resize(width: 360)
        let index = garland.lamps.count / 2
        let target = garland.lamps[index].anchor
        garland.point(at: CGPoint(x: target.x, y: target.y + 6), reduceMotion: false)
        #expect(garland.emphasis(for: garland.lamps[index]) == 1)
        #expect(garland.emphasis(for: garland.lamps[index + 1]) == 0)
        #expect(garland.lamps[index].velocity > garland.lamps[index + 1].velocity)

        let secondNeighborImpulse = garland.lamps[index + 2].velocity
        for _ in 0..<5 { garland.step(seconds: 1.0 / 30) }
        #expect(garland.lamps[index + 2].velocity > secondNeighborImpulse)
        garland.point(at: nil, reduceMotion: false)
        for _ in 0..<180 { garland.step(seconds: 1.0 / 30) }
        #expect(garland.lamps.allSatisfy { abs($0.angle) < 0.001 && abs($0.velocity) < 0.001 })
    }

    @Test func reduceMotionPreservesPointerHighlightWithoutAnImpulse() {
        var garland = GarlandMotion()
        garland.resize(width: 300)
        let first = garland.lamps[0].anchor
        garland.point(at: CGPoint(x: first.x, y: first.y + 6), reduceMotion: true)
        #expect(garland.emphasis(for: garland.lamps[0]) == 1)
        #expect(garland.lamps.allSatisfy { $0.angle == 0 && $0.velocity == 0 })
        garland.point(at: nil, reduceMotion: true)
        #expect(garland.emphasis(for: garland.lamps[0]) == 0)
    }

    @Test func snowAcceleratesBuildsBoundedDepthAndResetsOnResize() throws {
        var snow = SnowMotion()
        var random = SeededRandom()
        let size = CGSize(width: 350, height: 225)
        let seconds = 1.0 / 30
        snow.resize(width: size.width)
        for _ in 0..<7 { snow.step(seconds: seconds, size: size, random: &random) }
        let falling = try #require(snow.flakes.first { $0.landingBin == nil })
        snow.step(seconds: seconds, size: size, random: &random)
        let advanced = try #require(snow.flakes.first { $0.landingBin == nil })
        #expect(advanced.position.y > falling.position.y)
        #expect(advanced.speed > falling.speed)

        for _ in 0..<700 { snow.step(seconds: seconds, size: size, random: &random) }
        #expect(snow.depth.contains { $0 > 0 })
        #expect(snow.depth.allSatisfy { $0 <= 4 })
        #expect(snow.flakes.count <= 85)

        let previousBinCount = snow.depth.count
        snow.resize(width: size.width / 2)
        #expect(snow.flakes.isEmpty)
        #expect(snow.depth.count < previousBinCount)
        #expect(snow.depth.allSatisfy { $0 == 0 })
    }

    @MainActor @Test func decorationCannotReceiveClicksOrBecomeFirstResponder() {
        let surface = SeasonalSurface(frame: NSRect(x: 0, y: 0, width: 350, height: 225))
        surface.configure(effects: [.garland, .snow], reduceMotion: true)
        #expect(surface.hitTest(CGPoint(x: 20, y: 7)) == nil)
        #expect(surface.hitTest(CGPoint(x: 50, y: 50)) == nil)
        #expect(!surface.acceptsFirstResponder)
    }

    private struct SeededRandom: RandomNumberGenerator {
        private var state: UInt64 = 17

        mutating func next() -> UInt64 {
            state = state &* 2_862_933_555_777_941_757 &+ 3_037_000_493
            return state
        }
    }
}
