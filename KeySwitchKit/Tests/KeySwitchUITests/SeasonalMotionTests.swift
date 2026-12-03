import AppKit
import Testing
@testable import KeySwitchUI

struct SeasonalMotionTests {
    private static let frame = 1.0 / 60
    private static let screen = CGSize(width: 800, height: 600)
    private static let window = SeasonalDesktopWindow(id: 7, frame: CGRect(x: 200, y: 200, width: 400, height: 250))

    private static func snowfall() -> SnowMotion {
        var snow = SnowMotion()
        snow.reset(size: screen, top: 30)
        return snow
    }

    /// Steps the snow at 30 fps, reporting the windows four times a second like the overlay does.
    private static func run(
        _ snow: inout SnowMotion, seconds: Double, windows: [SeasonalDesktopWindow], dock: CGRect? = nil,
        random: inout SeededRandom
    ) {
        for step in 0..<Int(seconds * 30) {
            if step % 8 == 0 { snow.setWindows(windows, dock: dock, elapsed: 8.0 / 30, random: &random) }
            snow.step(seconds: 1.0 / 30, random: &random)
        }
    }

    /// Moves `window` at `velocity` (pt/s) for `seconds`, reporting it 60 times a second like the overlay does
    /// while a window moves, and returns where it ended up.
    private static func drag(
        _ snow: inout SnowMotion, _ window: SeasonalDesktopWindow, velocity: CGVector, seconds: Double,
        random: inout SeededRandom, each: (SnowMotion) -> Void = { _ in }
    ) -> SeasonalDesktopWindow {
        var frame = window.frame
        for step in 1...Int((seconds * 60).rounded()) {
            frame = window.frame.offsetBy(dx: velocity.dx * CGFloat(step) / 60, dy: velocity.dy * CGFloat(step) / 60)
            snow.setWindows([SeasonalDesktopWindow(id: window.id, frame: frame)], elapsed: Self.frame, random: &random)
            snow.step(seconds: Self.frame, random: &random)
            each(snow)
        }
        return SeasonalDesktopWindow(id: window.id, frame: frame)
    }

    /// Where the snow's weight is along its edge, measured from the edge's left end.
    private static func centroid(_ bank: SnowBank) -> CGFloat {
        let moment = bank.depth.indices.reduce(CGFloat(0)) { $0 + bank.depth[$1] * (bank.center(of: $1) - bank.originX) }
        return moment / max(bank.depth.reduce(0, +), 0.001)
    }

    private static func respectsAngleOfRepose(_ bank: SnowBank, tolerance: CGFloat) -> Bool {
        (0..<(bank.depth.count - 1)).allSatisfy { bin in
            let low = bank.depth[bin] < bank.depth[bin + 1] ? bin : bin + 1
            // A step steeper than `maxSlope` survives only where the lower side has no room left.
            return abs(bank.depth[bin] - bank.depth[bin + 1]) <= SnowBank.maxSlope + tolerance
                || bank.limit[low] - bank.depth[low] < 0.01
        }
    }

    // MARK: Garland

    @Test(arguments: [400, 1512, 1920] as [CGFloat])
    func ropeHangsFromItsHooksAndRestsWithNaturalSag(width: CGFloat) {
        var garland = GarlandMotion()
        garland.resize(width: width)
        let hooks = garland.pinned.indices.filter { garland.pinned[$0] }
        #expect(hooks.first == 0 && hooks.last == garland.nodes.count - 1)
        #expect(garland.nodes[0].x == GarlandMotion.inset)
        #expect(abs(garland.nodes[garland.nodes.count - 1].x - (width - GarlandMotion.inset)) < 0.001)
        for (left, right) in zip(hooks, hooks.dropFirst()) {
            let spacing = garland.nodes[right].x - garland.nodes[left].x
            #expect(spacing > 115 && spacing < 165)
        }
        #expect(!garland.bulbs.isEmpty)
        #expect(garland.bulbs.allSatisfy { !garland.pinned[$0.node] })
        #expect(!garland.isAwake)

        let rest = garland.nodes
        let restBulbs = garland.bulbs.map(\.position)
        // Wake it with a touch far too light to see, so that the solver really runs.
        let touch = restBulbs[0]
        garland.movePointer(to: touch, reduceMotion: false)
        garland.movePointer(to: CGPoint(x: touch.x + 0.02, y: touch.y), reduceMotion: false)
        garland.movePointer(to: nil, reduceMotion: false)
        #expect(garland.isAwake)
        for _ in 0..<180 { garland.step(seconds: Self.frame) }

        for hook in hooks {
            #expect(garland.nodes[hook] == rest[hook])
            #expect(garland.nodes[hook].y == 0)
        }
        #expect(zip(garland.nodes, rest).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 0.05 })
        #expect(zip(garland.bulbs, restBulbs).allSatisfy { hypot($0.position.x - $1.x, $0.position.y - $1.y) < 0.05 })
        #expect(!garland.isAwake)

        let sag = garland.nodes.map(\.y).max() ?? 0
        #expect(abs(sag - GarlandMotion.sag) < 1)
        #expect(garland.nodes.allSatisfy { $0.y >= 0 })
        let lowest = garland.bulbs.indices.map { garland.tip(ofBulb: $0).y }.max() ?? 0
        #expect(lowest > 20 && lowest < 32)
        #expect(garland.bulbs.indices.allSatisfy { abs(garland.angle(ofBulb: $0)) < 0.02 })
    }

    @Test func garlandNeedsRoomForAtLeastOneSpan() {
        var garland = GarlandMotion()
        garland.resize(width: 40)
        #expect(garland.nodes.isEmpty && garland.bulbs.isEmpty)
        garland.movePointer(to: CGPoint(x: 10, y: 10), reduceMotion: false)
        garland.movePointer(to: CGPoint(x: 20, y: 10), reduceMotion: false)
        garland.step(seconds: Self.frame)
        #expect(garland.nodes.isEmpty && !garland.isAwake)
    }

    @Test func pointerFlickSwingsTheNearestBulbTravelsAlongTheCableAndDiesOut() throws {
        var garland = GarlandMotion()
        garland.resize(width: 1512)
        let rest = garland.bulbs.map(\.position)
        let restNodes = garland.nodes

        // The first and third bulb of the second span, and a bulb one span further on.
        let secondHook = try #require(garland.pinned.indices.filter { garland.pinned[$0] }.dropFirst().first)
        let inSpan = garland.bulbs.indices.filter { garland.bulbs[$0].node > secondHook }
        let target = inSpan[0]
        let neighbor = inSpan[2]
        let far = inSpan[6]
        let center = garland.bulbs[target].position
        #expect(garland.bulbs[neighbor].position.x - center.x > GarlandMotion.pointerReach + 12)

        // Hovering, however often it is sampled, pushes nothing and wakes nothing.
        garland.movePointer(to: CGPoint(x: center.x - 8, y: center.y), reduceMotion: false)
        garland.movePointer(to: CGPoint(x: center.x - 8, y: center.y), reduceMotion: false)
        #expect(!garland.isAwake)
        #expect(garland.bulbs.indices.allSatisfy { garland.speed(ofBulb: $0) == 0 })
        #expect(garland.nodes.indices.allSatisfy { garland.speed(ofNode: $0) == 0 })

        for offset in stride(from: CGFloat(-4), through: 8, by: 4) {
            garland.movePointer(to: CGPoint(x: center.x + offset, y: center.y), reduceMotion: false)
        }
        #expect(garland.isAwake)
        #expect(garland.speed(ofBulb: target) > 20)
        #expect(garland.speed(ofBulb: target) <= GarlandMotion.maxSpeed)
        #expect(garland.speed(ofBulb: neighbor) == 0)
        #expect(garland.speed(ofBulb: far) == 0)
        #expect(garland.bulbs[target].flash > 0.5)
        #expect(garland.brightness(ofBulb: target, steady: false) > 0.9)

        var swing: CGFloat = 0
        var farSwing: CGFloat = 0
        var reached: CGFloat = 0
        var lifted: CGFloat = 0
        for _ in 0..<15 {
            garland.step(seconds: Self.frame)
            swing = max(swing, abs(garland.angle(ofBulb: target)))
            farSwing = max(farSwing, abs(garland.angle(ofBulb: far)))
            reached = max(reached, garland.speed(ofBulb: neighbor))
            lifted = max(lifted, zip(garland.nodes, restNodes).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0)
        }
        #expect(swing > 0.15)
        #expect(swing > 10 * farSwing)
        // The rope itself moved and carried the motion to a bulb the pointer never came near.
        #expect(lifted > 0.3)
        #expect(reached > 0.2)
        // The hooks hold whatever happens.
        #expect(garland.pinned.indices.allSatisfy { !garland.pinned[$0] || garland.nodes[$0] == restNodes[$0] })

        garland.movePointer(to: nil, reduceMotion: false)
        for _ in 0..<300 { garland.step(seconds: Self.frame) }
        #expect(zip(garland.bulbs, rest).allSatisfy { hypot($0.position.x - $1.x, $0.position.y - $1.y) < 0.1 })
        #expect(zip(garland.nodes, restNodes).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 0.1 })
        #expect(!garland.isAwake)
        #expect(garland.bulbs[target].flash < 0.01)
    }

    @Test func aWildFlickNeverTearsTheRopeOffOrThroughTheMenuBar() {
        var garland = GarlandMotion()
        garland.resize(width: 800)
        let rest = garland.nodes
        var x: CGFloat = 0
        for step in 0..<240 {
            // Back and forth across the whole string, faster than any hand.
            x = 400 + 380 * sin(CGFloat(step) * 0.35)
            garland.movePointer(to: CGPoint(x: x, y: 8 + 14 * cos(CGFloat(step) * 0.9)), reduceMotion: false)
            garland.step(seconds: Self.frame)
            #expect(garland.nodes.allSatisfy { $0.y >= 0 && $0.y < 60 && $0.x.isFinite })
            #expect(garland.bulbs.allSatisfy { $0.position.y >= 0 && $0.position.y < 70 })
        }
        #expect(garland.pinned.indices.allSatisfy { !garland.pinned[$0] || garland.nodes[$0] == rest[$0] })
        garland.movePointer(to: nil, reduceMotion: false)
        for _ in 0..<360 { garland.step(seconds: Self.frame) }
        #expect(zip(garland.nodes, rest).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 0.1 })
        #expect(!garland.isAwake)
    }

    @Test func reduceMotionKeepsTheHighlightWithoutMotion() {
        var garland = GarlandMotion()
        garland.resize(width: 800)
        let rest = garland.bulbs.map(\.position)
        let first = rest[0]
        garland.movePointer(to: CGPoint(x: first.x - 12, y: first.y), reduceMotion: true)
        garland.movePointer(to: first, reduceMotion: true)
        #expect(garland.emphasis(forBulb: 0) == 1)
        #expect(garland.emphasis(forBulb: 4) == 0)
        #expect(garland.brightness(ofBulb: 0, steady: true) > garland.brightness(ofBulb: 4, steady: true))
        #expect(garland.bulbs.map(\.position) == rest)
        #expect(!garland.isAwake)
        #expect(garland.bulbs.indices.allSatisfy { garland.speed(ofBulb: $0) == 0 && garland.bulbs[$0].flash == 0 })

        garland.movePointer(to: nil, reduceMotion: true)
        #expect(garland.emphasis(forBulb: 0) == 0)
    }

    @Test func lightShowCyclesProgramsWithoutEverGoingDark() {
        var garland = GarlandMotion()
        garland.resize(width: 800)
        var lowest = 1.0
        var highest = 0.0
        var previous = garland.bulbs.indices.map { garland.brightness(ofBulb: $0, steady: false) }
        var biggestJump = 0.0
        // Three programs of eight seconds each, plus the wrap-around; the rope sleeps all the while.
        for _ in 0..<(26 * 60) {
            garland.step(seconds: Self.frame)
            let levels = garland.bulbs.indices.map { garland.brightness(ofBulb: $0, steady: false) }
            lowest = min(lowest, levels.min() ?? 1)
            highest = max(highest, levels.max() ?? 0)
            biggestJump = max(biggestJump, zip(levels, previous).map { abs($0 - $1) }.max() ?? 0)
            previous = levels
        }
        #expect(!garland.isAwake)
        #expect(lowest >= 0.25)
        #expect(highest <= 1 && highest > 0.95)
        // Crossfades, not cuts.
        #expect(biggestJump < 0.08)
        #expect(Set(garland.bulbs.indices.map { garland.brightness(ofBulb: $0, steady: true) }).count == 1)
    }

    // MARK: Snow

    @Test func flakesAccelerateToABoundedTerminalSpeed() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        for _ in 0..<30 { snow.step(seconds: Self.frame, random: &random) }
        let falling = try #require(snow.flakes.first)
        #expect(falling.velocity.dy < falling.terminalSpeed)
        snow.step(seconds: Self.frame, random: &random)
        let advanced = try #require(snow.flakes.first)
        #expect(advanced.radius == falling.radius)
        #expect(advanced.position.y > falling.position.y)
        #expect(advanced.velocity.dy > falling.velocity.dy)

        for _ in 0..<(6 * 60) { snow.step(seconds: Self.frame, random: &random) }
        #expect(snow.flakes.allSatisfy { $0.radius >= SnowMotion.minRadius && $0.radius <= SnowMotion.maxRadius })
        #expect(snow.flakes.allSatisfy { $0.weight == 1 && $0.terminalSpeed >= 20 && $0.terminalSpeed <= 60 })
        #expect(snow.flakes.allSatisfy { $0.velocity.dy <= $0.terminalSpeed + 0.001 })
        let settled = snow.flakes.filter { $0.position.y > 150 }
        #expect(!settled.isEmpty)
        #expect(settled.allSatisfy { $0.velocity.dy > 0.9 * $0.terminalSpeed })
        // Sway and gusts stay gentle.
        #expect(snow.flakes.allSatisfy { abs($0.velocity.dx) < 34 })
    }

    @Test func flakeCountFollowsTheScreenAreaWithinBounds() {
        #expect(SnowMotion.flakeTarget(for: CGSize(width: 400, height: 300)) == 60)
        #expect(SnowMotion.flakeTarget(for: CGSize(width: 1512, height: 982)) == 371)
        #expect(SnowMotion.flakeTarget(for: CGSize(width: 3008, height: 1692)) == 380)

        var snow = SnowMotion()
        var random = SeededRandom()
        snow.reset(size: CGSize(width: 1512, height: 982), top: 37)
        snow.prewarm(random: &random)
        #expect(snow.flakes.count == 371)
        #expect(snow.flakes.allSatisfy { $0.position.y >= 0 && $0.position.y <= 982 })
        var most = 0
        for _ in 0..<(40 * 30) {
            snow.step(seconds: 1.0 / 30, random: &random)
            most = max(most, snow.flakes.count)
        }
        // Nothing was knocked off anything, so the room kept for such particles stays unused.
        #expect(most <= 371 + 40)
        #expect(snow.flakes.count > 250)
    }

    @Test func snowSettlesOnAWindowEdgeAndAlongTheBottomOfTheScreen() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 8, windows: [Self.window], random: &random)
        let young = try #require(snow.ledge(for: 7))
        #expect(snow.ledges.count == 1)
        #expect(young.baseline == 200 && young.originX == 200 && young.width == 400)
        #expect(young.fullness > 0.01 && young.fullness < 0.4)

        Self.run(&snow, seconds: 100, windows: [Self.window], random: &random)
        let ledge = try #require(snow.ledge(for: 7))
        #expect(ledge.fullness > 0.6)
        #expect(snow.floor.fullness > 0.5)
        #expect(snow.floor.baseline == 600 && snow.floor.width == 800)
        for (bank, cap) in [(ledge, SnowMotion.maxLedgeDepth), (snow.floor, SnowMotion.maxFloorDepth)] {
            #expect(bank.maxDepth == cap)
            #expect((bank.depth.max() ?? 0) > 0.5 * cap)
            #expect(bank.depth.indices.allSatisfy { bank.depth[$0] >= 0 && bank.depth[$0] <= bank.limit[$0] })
            #expect(bank.limit.allSatisfy { $0 <= cap })
            #expect(Self.respectsAngleOfRepose(bank, tolerance: 0.15))
        }
        // Nothing lies beside the window.
        #expect(ledge.depth(at: 190) == 0 && ledge.depth(at: 610) == 0)
        #expect(ledge.rest(at: 190) == nil && ledge.isOpen(at: 400))
        // Flakes keep falling behind the window: not everything stops at its edge.
        #expect(snow.flakes.contains { Self.window.frame.insetBy(dx: 20, dy: 20).contains($0.position) })
    }

    @Test func nothingRestsOnAWindowsRoundedCorners() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 110, windows: [Self.window], random: &random)
        let bank = try #require(snow.ledge(for: 7))
        let radius = SnowMotion.windowCornerRadius
        #expect(bank.cornerRadius == radius)

        // The edge the snow rests on follows a quarter circle at both ends: 16 pt down two points in, flat from
        // the radius on.
        #expect(abs(bank.drop[0] - (radius - (radius * radius - 24 * 24).squareRoot())) < 0.001)
        #expect(bank.rest(at: 202) == 200 + bank.drop[0])
        #expect(zip(bank.drop.prefix(8), bank.drop.dropFirst().prefix(8)).allSatisfy { $0 >= $1 })
        #expect(bank.drop == bank.drop.reversed())
        for bin in bank.drop.indices {
            let fromEnd = min(bank.center(of: bin) - 200, 600 - bank.center(of: bin))
            #expect((bank.drop[bin] == 0) == (fromEnd >= radius))
        }
        #expect(bank.rest(at: 400) == 200)

        // The depth tapers to nothing at both ends, and nothing at all lies on the steep start of the arc.
        #expect(bank.depth.first == 0 && bank.depth.last == 0 && bank.limit.first == 0 && bank.limit.last == 0)
        for bin in bank.depth.indices where bank.drop[bin] > 6 {
            #expect(bank.depth[bin] < 0.3)
            #expect(!bank.isOpen(at: bank.center(of: bin)))
        }
        // So the snow's surface never rises above the flat edge by more than it is deep there, and where the arc
        // is steep it stays under the arc of a window with a much smaller radius, too.
        for bin in bank.depth.indices where bank.drop[bin] > 0 {
            let fromEnd = min(bank.center(of: bin) - 200, 600 - bank.center(of: bin))
            let smaller: CGFloat = 12
            let inward = max(0, smaller - fromEnd)
            let smallArc = smaller - (smaller * smaller - inward * inward).squareRoot()
            #expect(bank.drop[bin] - bank.depth[bin] >= smallArc - 0.01 || fromEnd >= smaller)
        }
        #expect(bank.depth(at: 400) > 2)
        // A flake coming down on the corner falls on behind the window instead of stopping in the gap.
        #expect(!bank.isOpen(at: 203) && !bank.isOpen(at: 597) && bank.isOpen(at: 230))
    }

    @Test func aStripAnotherWindowIsInFrontOfCollectsNoSnowWhicheverIsInFront() throws {
        var random = SeededRandom()
        // Its frame crosses the strip above the first window's edge from x = 400 on.
        let other = SeasonalDesktopWindow(id: 8, frame: CGRect(x: 400, y: 100, width: 300, height: 300))
        for windows in [[other, Self.window], [Self.window, other]] {
            var snow = Self.snowfall()
            Self.run(&snow, seconds: 70, windows: windows, random: &random)
            #expect(snow.ledges.count == 2)
            let above = try #require(snow.ledge(for: 8))
            let below = try #require(snow.ledge(for: 7))
            #expect(!above.isCovered.contains(true) && above.fullness > 0.4)
            #expect(below.depth(at: 300) > 1)
            let hidden = below.depth.indices.filter { below.center(of: $0) > 402 }
            #expect(hidden.allSatisfy { below.isCovered[$0] && below.depth[$0] == 0 })
            #expect(!below.isOpen(at: 500) && below.isOpen(at: 300) && below.isCovered(at: 500))
        }

        var snow = Self.snowfall()
        Self.run(&snow, seconds: 70, windows: [Self.window, other], random: &random)
        // The other window goes away: the bank stays as it is and may now collect snow all along.
        let before = try #require(snow.ledge(for: 7))
        snow.setWindows([Self.window], elapsed: 0.25, random: &random)
        let uncovered = try #require(snow.ledge(for: 7))
        #expect(snow.ledges.count == 1)
        #expect(uncovered.depth(at: 300) == before.depth(at: 300))
        #expect(uncovered.isOpen(at: 500) && uncovered.depth(at: 500) == 0)
        Self.run(&snow, seconds: 40, windows: [Self.window], random: &random)
        let grown = try #require(snow.ledge(for: 7)).depth(at: 500)
        #expect(grown > 0.5)

        // A window passing in front hides the snow without touching it: nothing pops when it has passed.
        snow.setWindows([Self.window, other], elapsed: 0.25, random: &random)
        let hidden = try #require(snow.ledge(for: 7))
        #expect(hidden.isCovered(at: 500) && hidden.depth(at: 500) == grown)
        #expect(!snow.flakes.contains { $0.weight > 1 })

        // A window right under the menu bar has no room for snow; one too narrow gets no bank at all.
        snow.setWindows([
            SeasonalDesktopWindow(id: 9, frame: CGRect(x: 0, y: 30, width: 800, height: 500)),
            SeasonalDesktopWindow(id: 10, frame: CGRect(x: 20, y: 300, width: 40, height: 100)),
        ], elapsed: 0.25, random: &random)
        #expect(snow.ledges.map(\.id) == [9])
        #expect(snow.ledge(for: 9)?.hasHeadroom == false && snow.ledge(for: 9)?.isOpen(at: 400) == false)
    }

    @Test func aBankFollowsASlowMoveAndKeepsMostOfItsSnow() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 70, windows: [Self.window], random: &random)
        let resting = try #require(snow.ledge(for: 7))
        let balance = Self.centroid(resting)
        #expect(resting.area > 300)

        // Dragged to the right at 250 pt/s for 0.8 s.
        var lag: CGFloat = 0
        var slowest: CGFloat = .infinity
        var midway = resting
        var samples = 0
        let moved = Self.drag(&snow, Self.window, velocity: CGVector(dx: 250, dy: 0), seconds: 0.8, random: &random) { snow in
            guard let bank = snow.ledge(for: 7) else { return }
            samples += 1
            lag = min(lag, Self.centroid(bank) - balance)
            if samples <= 3 { slowest = min(slowest, bank.velocity.dx) }
            if samples == 24 { midway = bank }
        }
        #expect(moved.frame.minX == 400)
        // The bank is the same bank, on the window, all the way.
        #expect(midway.id == 7 && abs(midway.originX - 300) < 0.001 && midway.baseline == 200)
        // The snow takes a moment to pick up the window's speed, then rides along a little behind where it lay.
        #expect(slowest < 200)
        #expect(abs(midway.velocity.dx - 250) < 5)
        #expect(lag < -8 && lag > -40)
        #expect(Self.centroid(midway) < balance - 5)
        #expect(midway.area > 0.9 * resting.area)

        // The window stops: the snow sloshes forward again and comes to rest about where it was.
        let stopped = Self.drag(&snow, moved, velocity: .zero, seconds: 0.6, random: &random)
        let settled = try #require(snow.ledge(for: 7))
        #expect(stopped == moved && settled.originX == 400)
        #expect(abs(settled.velocity.dx) < 1 && settled.lift == 0)
        // A little further forward, for what spilled off the trailing end.
        #expect(abs(Self.centroid(settled) - balance) < 12)
        #expect(settled.area > 0.85 * resting.area)
        // What little came off spilled from the ends as clumps that fall past the window.
        let clumps = snow.flakes.filter { $0.weight > 1 }
        #expect(clumps.allSatisfy { !$0.settles })
        #expect(clumps.compactMap(\.snow).reduce(0, +) < 0.15 * resting.area)
        #expect(!snow.hasBanksInMotion)
    }

    @Test func aFastMoveKnocksMostOfTheSnowOffWithItsOwnVelocity() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 70, windows: [Self.window], random: &random)
        let resting = try #require(snow.ledge(for: 7))
        #expect(!snow.flakes.contains { $0.weight > 1 })

        // The first sixtieth of a second of a drag at 1800 pt/s.
        let first = Self.window.frame.offsetBy(dx: 30, dy: 0)
        snow.setWindows([SeasonalDesktopWindow(id: 7, frame: first)], elapsed: Self.frame, random: &random)
        let jerked = try #require(snow.ledge(for: 7))
        let knocked = snow.flakes.filter { $0.weight > 1 }
        #expect(jerked.originX == 230)
        #expect(knocked.count >= 10)
        // The snow has barely started to move, and the clumps leave with the snow's velocity, not the window's.
        #expect(jerked.velocity.dx > 50 && jerked.velocity.dx < 600)
        let mean = knocked.map(\.velocity.dx).reduce(0, +) / CGFloat(knocked.count)
        #expect(abs(mean - jerked.velocity.dx) < 30)
        #expect(knocked.allSatisfy { $0.velocity.dx < 900 && $0.velocity.dy < 0 && !$0.settles })
        // They start on the bank, spread along it.
        #expect(knocked.allSatisfy { $0.position.y < 201 + SnowMotion.windowCornerRadius && $0.position.y > 185 })
        #expect((knocked.map(\.position.x).min() ?? 999) < 330 && (knocked.map(\.position.x).max() ?? 0) > 500)

        let moved = Self.drag(
            &snow, SeasonalDesktopWindow(id: 7, frame: first), velocity: CGVector(dx: 1800, dy: 0), seconds: 0.15,
            random: &random
        )
        let after = try #require(snow.ledge(for: 7))
        #expect(after.originX == moved.frame.minX)
        #expect(after.area < 0.4 * resting.area)
        // All of it is in the air or still on the window; none of it vanished.
        let airborne = snow.flakes.filter { $0.weight > 1 }.compactMap(\.snow).reduce(0, +)
        #expect(abs(airborne + after.area - resting.area) < 0.08 * resting.area)

        // Left behind by the window, the clumps fall, and faster than snow from the sky.
        let clumps = snow.flakes.filter { $0.weight > 1 }
        let height = clumps.map(\.position.y).reduce(0, +) / CGFloat(clumps.count)
        _ = Self.drag(&snow, moved, velocity: .zero, seconds: 1, random: &random)
        let later = snow.flakes.filter { $0.weight > 1 }
        #expect(later.count >= clumps.count)
        #expect(later.map(\.position.y).reduce(0, +) / CGFloat(later.count) > height + 60)
        #expect(later.allSatisfy { $0.terminalSpeed > 50 })
    }

    @Test func aWindowThatJumpsLeavesItsSnowBehind() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        let wide = CGSize(width: 1600, height: 600)
        snow.reset(size: wide, top: 30)
        Self.run(&snow, seconds: 60, windows: [Self.window], random: &random)
        let lying = try #require(snow.ledge(for: 7)).area
        let before = snow.flakes.count

        snow.setWindows(
            [SeasonalDesktopWindow(id: 7, frame: Self.window.frame.offsetBy(dx: 900, dy: 40))], elapsed: 0.25, random: &random
        )
        let bank = try #require(snow.ledge(for: 7))
        #expect(bank.originX == 1100 && bank.baseline == 240 && bank.area == 0 && bank.velocity == .zero)
        let left = Array(snow.flakes[before...])
        #expect(left.count >= 12)
        #expect(left.allSatisfy { $0.position.x > 195 && $0.position.x < 605 && $0.position.y < 230 })
        #expect(left.allSatisfy { abs($0.velocity.dx) < 12 })
        #expect(abs(left.compactMap(\.snow).reduce(0, +) - lying) < 13)
    }

    @Test func aQuickMoveDownLeavesTheSnowInTheAirAndAMoveUpKeepsIt() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 70, windows: [Self.window], random: &random)
        let resting = try #require(snow.ledge(for: 7))

        // A calm move down: the edge sinks from under the snow, which follows it in one piece.
        var highest: CGFloat = 0
        var lower = Self.drag(&snow, Self.window, velocity: CGVector(dx: 0, dy: 200), seconds: 0.3, random: &random) { snow in
            highest = max(highest, snow.ledge(for: 7)?.lift ?? 0)
        }
        lower = Self.drag(&snow, lower, velocity: .zero, seconds: 0.3, random: &random)
        var bank = try #require(snow.ledge(for: 7))
        #expect(highest > 3 && highest < SnowBank.breakHeight)
        #expect(bank.baseline == 260 && bank.lift == 0 && bank.velocity.dy == 0)
        #expect(bank.area > 0.98 * resting.area)
        #expect(!snow.flakes.contains { $0.weight > 1 })

        // A move up presses the snow together and keeps all of it.
        var pressed: CGFloat = 0
        var upper = Self.drag(&snow, lower, velocity: CGVector(dx: 0, dy: -900), seconds: 0.1, random: &random) { snow in
            pressed = max(pressed, snow.ledge(for: 7)?.squash ?? 0)
            #expect(snow.ledge(for: 7)?.lift == 0)
        }
        upper = Self.drag(&snow, upper, velocity: .zero, seconds: 0.6, random: &random)
        bank = try #require(snow.ledge(for: 7))
        #expect(pressed > 0.15 && pressed <= 0.35)
        #expect(bank.squash < 0.01 && bank.baseline == 170)
        #expect(bank.area > 0.97 * resting.area)

        // A quick move down: the snow stays where it was, falls apart and comes down after the window.
        let lying = bank.area
        var hung = false
        let dropped = Self.drag(&snow, upper, velocity: CGVector(dx: 0, dy: 900), seconds: 0.2, random: &random) { snow in
            if let bank = snow.ledge(for: 7), bank.lift > 10, bank.area > 0.9 * lying { hung = true }
        }
        bank = try #require(snow.ledge(for: 7))
        let falling = snow.flakes.filter { $0.weight > 1 }
        #expect(hung)
        #expect(dropped.frame.minY == 350 && bank.baseline == 350)
        #expect(bank.area < 0.2 * lying)
        #expect(falling.count >= 20)
        // The flakes are above the window's new edge, where the snow was left, and may land on it again.
        #expect(falling.allSatisfy { $0.settles && $0.position.y < 350 && $0.position.y > 150 && $0.velocity.dy > 0 })
        _ = Self.drag(&snow, dropped, velocity: .zero, seconds: 3, random: &random)
        #expect(!snow.flakes.contains { $0.weight > 1 && $0.position.y < 340 })
        #expect((snow.ledge(for: 7)?.area ?? 0) > 0.35 * lying)
    }

    @Test func aResizeDropsOnlyTheSnowThatLostItsSupport() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 70, windows: [Self.window], random: &random)
        let wide = try #require(snow.ledge(for: 7))
        let before = snow.flakes.count

        // The right edge comes in by 150 pt: the window now ends at x = 450.
        let narrow = SeasonalDesktopWindow(id: 7, frame: CGRect(x: 200, y: 200, width: 250, height: 250))
        snow.setWindows([narrow], elapsed: Self.frame, random: &random)
        let bank = try #require(snow.ledge(for: 7))
        #expect(bank.width == 250 && bank.originX == 200 && bank.velocity.dx == 0)
        // Where the edge is still flat the snow lies exactly where it lay on the screen.
        for x in stride(from: CGFloat(232), through: 418, by: 6) {
            #expect(abs(bank.depth(at: x) - wide.depth(at: x)) < 0.35)
        }
        #expect(bank.depth.last == 0)
        // What came off was beyond the new end or on its new corner, and all of it is falling.
        let dropped = Array(snow.flakes[before...])
        #expect(dropped.count >= 12)
        #expect(dropped.allSatisfy { $0.position.x > 418 && $0.position.x < 605 && $0.weight > 1 })
        #expect(dropped.allSatisfy { abs($0.velocity.dx) < 12 })
        #expect(dropped.contains { $0.position.x > 460 && $0.settles })
        #expect(abs(dropped.compactMap(\.snow).reduce(0, +) + bank.area - wide.area) < 0.06 * wide.area)

        // The left edge moves right by 60 pt: the same on the other side.
        let count = snow.flakes.count
        snow.setWindows(
            [SeasonalDesktopWindow(id: 7, frame: CGRect(x: 260, y: 200, width: 190, height: 250))], elapsed: Self.frame,
            random: &random
        )
        let shorter = try #require(snow.ledge(for: 7))
        #expect(shorter.originX == 260 && shorter.width == 190)
        #expect(abs(shorter.depth(at: 350) - bank.depth(at: 350)) < 0.35)
        #expect(snow.flakes[count...].allSatisfy { $0.position.x < 292 })
        #expect(snow.flakes.count > count)

        // Growing drops nothing.
        let quiet = snow.flakes.count
        snow.setWindows([Self.window], elapsed: Self.frame, random: &random)
        #expect(snow.flakes.count == quiet)
        #expect(abs((snow.ledge(for: 7)?.depth(at: 350) ?? 0) - shorter.depth(at: 350)) < 0.35)
    }

    @Test func aClosedWindowShedsFlakesInProportionToItsSnow() throws {
        var random = SeededRandom()
        var counts: [Int] = []
        var volumes: [CGFloat] = []
        for seconds in [12.0, 30, 100] {
            var snow = Self.snowfall()
            Self.run(&snow, seconds: seconds, windows: [Self.window], random: &random)
            let bank = try #require(snow.ledge(for: 7))
            let before = snow.flakes.count
            snow.setWindows([], elapsed: 0.25, random: &random)
            #expect(snow.ledges.isEmpty)
            let shed = Array(snow.flakes[before...])
            counts.append(shed.count)
            volumes.append(bank.area)
            // One particle per `sprayArea` of snow, together carrying all of it, starting where it lay.
            #expect(abs(shed.count - Int(bank.area / SnowMotion.sprayArea)) <= 1)
            #expect(abs(shed.compactMap(\.snow).reduce(0, +) - bank.area) < SnowMotion.sprayArea + 0.01)
            #expect(shed.allSatisfy { $0.settles && $0.position.x > 195 && $0.position.x < 605 })
            #expect(shed.allSatisfy { $0.position.y < 201 + SnowMotion.windowCornerRadius && $0.position.y > 188 })
        }
        #expect(volumes[0] < volumes[1] && volumes[1] < volumes[2])
        #expect(counts[0] < counts[1] && counts[1] < counts[2])
        #expect(counts[0] >= 3 && counts[2] > 36 && counts[2] <= SnowMotion.maxShed)

        // A long, full edge is capped, and the snow still comes down: to the floor it fell onto.
        var snow = SnowMotion()
        snow.reset(size: CGSize(width: 1600, height: 600), top: 30)
        let long = SeasonalDesktopWindow(id: 3, frame: CGRect(x: 100, y: 200, width: 1400, height: 200))
        Self.run(&snow, seconds: 110, windows: [long], random: &random)
        let lying = try #require(snow.ledge(for: 3)).area
        let floor = snow.floor.area
        let before = snow.flakes.count
        #expect(lying / SnowMotion.sprayArea > CGFloat(SnowMotion.maxShed))
        snow.setWindows([], elapsed: 0.25, random: &random)
        #expect(snow.flakes.count - before == SnowMotion.maxShed)
        #expect(snow.flakes.count <= SnowMotion.flakeTarget(for: snow.size) + SnowMotion.extraFlakes)
        Self.run(&snow, seconds: 12, windows: [], random: &random)
        #expect(!snow.flakes.contains { $0.weight > 1 })
        #expect(snow.floor.area > floor + 0.3 * lying)
    }

    @Test func windowsThatLeaveTogetherKeepTheirSnowForWhenTheyComeBack() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        let second = SeasonalDesktopWindow(id: 8, frame: CGRect(x: 60, y: 380, width: 300, height: 120))
        Self.run(&snow, seconds: 60, windows: [Self.window, second], random: &random)
        let first = try #require(snow.ledge(for: 7))
        let other = try #require(snow.ledge(for: 8))
        let flakes = snow.flakes.count

        // Another Space: both are gone in the same instant, and nothing rains down.
        snow.setWindows([], elapsed: 0.25, random: &random)
        #expect(snow.ledges.isEmpty && snow.flakes.count == flakes)
        Self.run(&snow, seconds: 5, windows: [], random: &random)
        // Back again, one of them somewhere else.
        let elsewhere = SeasonalDesktopWindow(id: 8, frame: second.frame.offsetBy(dx: 300, dy: -40))
        snow.setWindows([Self.window, elsewhere], elapsed: 0.25, random: &random)
        #expect(snow.ledge(for: 7)?.depth == first.depth)
        #expect(snow.ledge(for: 8)?.depth == other.depth)
        #expect(snow.ledge(for: 8)?.originX == 360 && snow.ledge(for: 8)?.baseline == 340)
        #expect(!snow.flakes.contains { $0.weight > 1 })
    }

    // MARK: Dock

    @Test func snowLiesOnACentredDockAndOnTheScreenEdgeBesideIt() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        let dock = CGRect(x: 250, y: 522, width: 300, height: 78)
        Self.run(&snow, seconds: 100, windows: [], dock: dock, random: &random)

        // On the platter: across its width only, with rounded ends like a window's, but a larger radius.
        let onDock = try #require(snow.ledge(for: SnowMotion.dockID))
        #expect(snow.ledges.count == 1)
        #expect(onDock.originX == 250 && onDock.width == 300 && onDock.baseline == 522)
        #expect(onDock.cornerRadius == SnowMotion.dockCornerRadius(for: dock))
        #expect(onDock.cornerRadius > SnowMotion.windowCornerRadius && onDock.cornerRadius <= 36)
        #expect(onDock.fullness > 0.5 && onDock.depth(at: 400) > 2)
        #expect(onDock.depth.first == 0 && onDock.depth.last == 0 && onDock.drop[0] > 18)
        #expect(onDock.rest(at: 240) == nil && onDock.rest(at: 560) == nil)

        // Beside it the snow lies on the bottom edge of the screen; under the platter there is none.
        #expect(snow.floor.baseline == 600 && snow.floor.originX == 0 && snow.floor.width == 800)
        #expect(snow.floor.depth(at: 120) > 3 && snow.floor.depth(at: 680) > 3)
        for bin in snow.floor.depth.indices where snow.floor.center(of: bin) > 252 && snow.floor.center(of: bin) < 548 {
            #expect(snow.floor.isCovered[bin] && snow.floor.depth[bin] < 0.01)
        }
        // Nothing falls on behind the platter, which is glass.
        #expect(!snow.flakes.contains { dock.insetBy(dx: 2, dy: 6).contains($0.position) })

        // The Dock grows by 40 pt on each side: its snow stays where it is, and the floor under the new ends
        // clears instead of popping.
        let middle = onDock.depth(at: 400)
        let beside = snow.floor.depth(at: 230)
        let wider = CGRect(x: 210, y: 522, width: 380, height: 78)
        snow.setWindows([], dock: wider, elapsed: 1, random: &random)
        let grown = try #require(snow.ledge(for: SnowMotion.dockID))
        #expect(grown.width == 380 && abs(grown.depth(at: 400) - middle) < 0.35)
        #expect(snow.floor.depth(at: 230) == beside)
        Self.run(&snow, seconds: 2, windows: [], dock: wider, random: &random)
        #expect(snow.floor.depth(at: 230) < 0.05 * beside)

        // The Dock hides: its snow comes down, and the floor is whole again.
        let lying = try #require(snow.ledge(for: SnowMotion.dockID)).area
        let flakes = snow.flakes.count
        snow.setWindows([], dock: CGRect(x: 210, y: 598, width: 380, height: 78), elapsed: 1, random: &random)
        #expect(snow.ledges.isEmpty)
        // One particle per `sprayArea`; snow that had only just landed comes down with the rest.
        let shed = snow.flakes.count - flakes
        #expect(shed >= Int(lying / SnowMotion.sprayArea) && shed <= Int(lying / SnowMotion.sprayArea) + 8)
        #expect(!snow.floor.isCovered.contains(true))
        Self.run(&snow, seconds: 60, windows: [], random: &random)
        #expect(snow.floor.depth(at: 400) > 2)
    }

    @Test func withoutADockTheSnowLiesAlongTheWholeBottomEdge() {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 100, windows: [], dock: nil, random: &random)
        #expect(snow.ledges.isEmpty)
        #expect(snow.floor.baseline == 600 && !snow.floor.isCovered.contains(true))
        #expect(stride(from: CGFloat(40), through: 760, by: 40).allSatisfy { snow.floor.depth(at: $0) > 2 })
        #expect(snow.floor.depth.first.map { $0 < 0.6 * SnowMotion.maxFloorDepth } == true)
    }

    @Test func aDockAtTheSideIsATallObstacleWithSnowOnTop() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        let dock = CGRect(x: 0, y: 150, width: 72, height: 300)
        Self.run(&snow, seconds: 100, windows: [Self.window], dock: dock, random: &random)
        let onDock = try #require(snow.ledge(for: SnowMotion.dockID))
        #expect(snow.ledges.count == 2)
        #expect(onDock.baseline == 150 && onDock.originX == 0 && onDock.width == 72)
        // Narrow and round: only its middle holds snow.
        #expect(onDock.cornerRadius <= 32 && onDock.depth(at: 36) > 0.5 && onDock.depth.first == 0)
        // The whole floor is the screen's bottom edge, under the Dock's column too.
        #expect(!snow.floor.isCovered.contains(true))
        #expect(snow.floor.depth(at: 36) > 0.5 && snow.floor.depth(at: 400) > 2)
        #expect((snow.ledge(for: 7)?.fullness ?? 0) > 0.5)
        #expect(!snow.flakes.contains { dock.insetBy(dx: 2, dy: 6).contains($0.position) })

        // A Dock standing on the bottom edge keeps the floor under it clear, whatever its shape.
        var standing = Self.snowfall()
        Self.run(&standing, seconds: 60, windows: [], dock: CGRect(x: 0, y: 200, width: 72, height: 400), random: &random)
        #expect(standing.floor.depth(at: 36) < 0.01 && standing.floor.depth(at: 400) > 2)
    }

    // MARK: Pointer

    @Test func sweepingABankRemovesSnowAndThrowsItIntoTheAir() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 100, windows: [Self.window], random: &random)
        let ledge = try #require(snow.ledge(for: 7))
        let floorBefore = snow.floor.depth
        let flakesBefore = snow.flakes.count
        #expect(ledge.depth(at: 400) > 1.5)

        // Resting on the bank does nothing.
        snow.movePointer(to: CGPoint(x: 340, y: 198), velocity: .zero, random: &random)
        snow.movePointer(to: CGPoint(x: 340, y: 198), velocity: .zero, random: &random)
        #expect(snow.ledge(for: 7)?.depth == ledge.depth)
        #expect(snow.flakes.count == flakesBefore)

        for x in stride(from: CGFloat(350), through: 450, by: 10) {
            snow.movePointer(to: CGPoint(x: x, y: 198), velocity: CGVector(dx: 600, dy: 0), random: &random)
        }
        let swept = try #require(snow.ledge(for: 7))
        #expect(swept.depth(at: 400) < ledge.depth(at: 400) - 1)
        #expect(swept.area < ledge.area - 40)
        // Far from the pointer the bank, and the floor below, are untouched.
        #expect(swept.depth(at: 250) == ledge.depth(at: 250))
        #expect(snow.floor.depth == floorBefore)

        let thrown = snow.flakes[flakesBefore...]
        #expect(thrown.count >= 3)
        #expect(thrown.allSatisfy { $0.settles && $0.snow == SnowMotion.sprayArea && $0.velocity.dy < 0 && $0.position.y < 200 })
        #expect(thrown.allSatisfy { hypot($0.velocity.dx, $0.velocity.dy) <= SnowMotion.maxFlakeSpeed + 0.001 })
        // Thrown along the pointer's travel.
        #expect(thrown.map(\.velocity.dx).reduce(0, +) / CGFloat(thrown.count) > 60)

        // The snow along the bottom of the screen is swept the same way.
        snow.movePointer(to: nil, velocity: .zero, random: &random)
        for x in stride(from: CGFloat(100), through: 180, by: 10) {
            snow.movePointer(to: CGPoint(x: x, y: 598), velocity: CGVector(dx: 600, dy: 0), random: &random)
        }
        #expect(snow.floor.area < floorBefore.reduce(0, +) * snow.floor.binWidth - 40)
        #expect(snow.flakes.count <= SnowMotion.flakeTarget(for: Self.screen) + SnowMotion.extraFlakes)
    }

    @Test func movingPointerBlowsNearbyFlakesAlongItsTravel() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        snow.prewarm(random: &random)
        let near = try #require(snow.flakes.indices.min {
            abs(snow.flakes[$0].position.y - 300) < abs(snow.flakes[$1].position.y - 300)
        })
        let position = snow.flakes[near].position
        let far = try #require(snow.flakes.indices.first {
            hypot(snow.flakes[$0].position.x - position.x, snow.flakes[$0].position.y - position.y) > 120
        })
        let before = snow.flakes

        snow.movePointer(to: CGPoint(x: position.x - 10, y: position.y + 6), velocity: .zero, random: &random)
        #expect(snow.flakes.map(\.velocity) == before.map(\.velocity))
        snow.movePointer(to: CGPoint(x: position.x + 10, y: position.y + 6), velocity: CGVector(dx: 500, dy: 0), random: &random)
        #expect(snow.flakes[near].velocity.dx > before[near].velocity.dx + 20)
        #expect(snow.flakes[near].velocity.dy == before[near].velocity.dy)
        #expect(snow.flakes[far].velocity == before[far].velocity)
        #expect(snow.flakes.allSatisfy { hypot($0.velocity.dx, $0.velocity.dy) <= SnowMotion.maxFlakeSpeed + 0.001 })

        // The push dies away and the flake goes back to falling.
        snow.movePointer(to: nil, velocity: .zero, random: &random)
        let radius = snow.flakes[near].radius
        for _ in 0..<120 { snow.step(seconds: Self.frame, random: &random) }
        let later = try #require(snow.flakes.first { $0.radius == radius })
        #expect(abs(later.velocity.dx) < 34)
    }

    // MARK: Limits

    @Test func banksAreCappedAndMelt() {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 400, windows: [Self.window], random: &random)
        for bank in snow.ledges + [snow.floor] {
            #expect(bank.depth.indices.allSatisfy { bank.depth[$0] <= bank.limit[$0] })
            #expect((bank.depth.max() ?? 0) <= bank.maxDepth)
            // Full, but for what melts between two flakes.
            #expect(bank.fullness > 0.85 && bank.fullness <= 1)
        }

        var bank = SnowBank(id: 1, originX: 100, baseline: 300, width: 200, maxDepth: 9)
        bank.fill(fraction: 1)
        #expect(bank.fullness == 1)
        for _ in 0..<300 { bank.melt(seconds: 1, timeConstant: SnowMotion.meltTime) }
        #expect(abs(bank.fullness - exp(-1)) < 0.01)
    }

    @Test func aPileSlumpsToTheAngleOfRepose() {
        var bank = SnowBank(id: 1, originX: 100, baseline: 300, width: 200, maxDepth: 9)
        // Far more than fits in one place.
        for _ in 0..<40 { bank.deposit(area: 20, at: 200) }
        #expect(bank.area == 0)
        for _ in 0..<600 {
            bank.settle(seconds: 1.0 / 60)
            bank.relax(seconds: 1.0 / 60)
        }
        #expect(bank.depth(at: 200) > 2)
        #expect(bank.depth(at: 90) == 0 && bank.depth(at: 310) == 0)
        #expect(bank.depth.indices.allSatisfy { bank.depth[$0] <= bank.limit[$0] })
        #expect(Self.respectsAngleOfRepose(bank, tolerance: 0.01))
    }

    @Test func reduceMotionSnowIsStaticOnTheFloorAndTheDock() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 20, windows: [Self.window], random: &random)
        snow.settleStatic()
        #expect(snow.flakes.isEmpty && snow.ledges.isEmpty)

        var again = Self.snowfall()
        again.settleStatic()
        #expect(again.floor.depth == snow.floor.depth)
        #expect(abs(snow.floor.fullness - 0.8) < 0.001)
        let middle = snow.floor.depth.dropFirst(3).dropLast(3)
        #expect(middle.allSatisfy { $0 > 2 })
        // Gentle hills, no steps.
        #expect(zip(middle, middle.dropFirst()).allSatisfy { abs($0 - $1) < 1.3 })

        // With a Dock: the same on its platter, and nothing under it.
        snow.settleStatic(dock: CGRect(x: 250, y: 522, width: 300, height: 78))
        let onDock = try #require(snow.ledge(for: SnowMotion.dockID))
        #expect(snow.flakes.isEmpty && snow.ledges.count == 1)
        #expect(abs(onDock.fullness - 0.8) < 0.001 && onDock.depth.first == 0)
        #expect(snow.floor.depth(at: 400) == 0 && snow.floor.depth(at: 120) > 2)
    }

    @Test func resetStartsOverAndLongFramesAreClamped() {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 20, windows: [Self.window], random: &random)
        #expect(!snow.flakes.isEmpty && snow.floor.area > 0 && !snow.ledges.isEmpty)
        snow.reset(size: CGSize(width: 400, height: 600), top: 30)
        #expect(snow.flakes.isEmpty && snow.ledges.isEmpty && snow.time == 0)
        #expect(snow.floor.area == 0 && snow.floor.width == 400)
        snow.step(seconds: 3, random: &random)
        #expect(snow.time == SnowMotion.maxFrame)

        var garland = GarlandMotion()
        garland.resize(width: 1512)
        let nodes = garland.nodes.count
        garland.step(seconds: 3)
        #expect(garland.lightTime == GarlandMotion.maxFrame)
        garland.resize(width: 800)
        #expect(garland.nodes.count < nodes)
        #expect(garland.pointer == nil && garland.lightTime == 0 && !garland.isAwake)
    }

    // MARK: Scene

    @MainActor @Test func sceneKeepsOneLayerPerFlakeAndMovesABankWithItsWindow() throws {
        let geometry = SeasonalDesktopScene.Geometry(size: Self.screen, barHeight: 30, scale: 2)
        let scene = SeasonalDesktopScene(geometry: geometry, seed: 11)
        scene.configure(effects: [.garland, .snow], reduceMotion: false)
        #expect(scene.root.frame.size == Self.screen)
        #expect(scene.snow.flakes.count == SnowMotion.flakeTarget(for: Self.screen))
        let hosts = try #require(scene.root.sublayers)
        #expect(hosts.count == 3)
        let (banks, flakes, garland) = (hosts[0], hosts[1], hosts[2])
        // Cable, its edge, the hooks, and a halo and a glass per bulb.
        #expect(garland.sublayers?.count == 3 + 2 * scene.garland.bulbs.count)

        for step in 0..<(20 * 30) {
            if step % 8 == 0 { scene.setWindows([Self.window], elapsed: 8.0 / 30) }
            scene.advance(by: 1.0 / 30, pointer: CGPoint(x: 700, y: 500))
        }
        #expect(scene.snow.ledges.count == 1)
        #expect(banks.sublayers?.count == 2)
        #expect(!scene.windowsAreMoving && !scene.wantsFullFrameRate)
        let shown = flakes.sublayers?.filter { !$0.isHidden } ?? []
        #expect(shown.count == scene.snow.flakes.count)
        // Layers are y-up, the simulation y-down.
        let first = try #require(scene.snow.flakes.first)
        #expect(flakes.sublayers?.first?.position == CGPoint(x: first.position.x, y: 600 - first.position.y))
        // A bank's layers sit at its window's top-left corner.
        #expect(banks.sublayers?.contains { $0.position == CGPoint(x: 200, y: 400) } == true)
        #expect(banks.sublayers?.contains { $0.position == CGPoint(x: 0, y: 0) } == true)

        // The window moves: its bank's layers go with it at once, and the scene asks to be driven faster.
        scene.setWindows([SeasonalDesktopWindow(id: 7, frame: Self.window.frame.offsetBy(dx: 3, dy: -2))], elapsed: Self.frame)
        #expect(banks.sublayers?.contains { $0.position == CGPoint(x: 203, y: 402) } == true)
        #expect(scene.windowsAreMoving && scene.wantsFullFrameRate)
        for _ in 0..<60 {
            scene.setWindows([SeasonalDesktopWindow(id: 7, frame: Self.window.frame.offsetBy(dx: 3, dy: -2))], elapsed: Self.frame)
            scene.advance(by: Self.frame, pointer: nil)
        }
        #expect(!scene.windowsAreMoving && !scene.wantsFullFrameRate)

        // A flick at the garland asks for the full frame rate until it hangs still again.
        let bulb = scene.garland.bulbs[3].position
        scene.advance(by: Self.frame, pointer: CGPoint(x: bulb.x - 12, y: bulb.y + 30))
        scene.advance(by: Self.frame, pointer: CGPoint(x: bulb.x + 12, y: bulb.y + 30))
        #expect(scene.wantsFullFrameRate)
        for _ in 0..<360 { scene.advance(by: Self.frame, pointer: nil) }
        #expect(!scene.wantsFullFrameRate)

        // Over a window the pointer belongs to that window: the garland behind it is left alone.
        scene.setWindows([SeasonalDesktopWindow(id: 9, frame: CGRect(x: bulb.x - 60, y: 30, width: 200, height: 200))], elapsed: 0.25)
        scene.advance(by: Self.frame, pointer: CGPoint(x: bulb.x - 12, y: bulb.y + 30))
        scene.advance(by: Self.frame, pointer: CGPoint(x: bulb.x + 12, y: bulb.y + 30))
        #expect(!scene.garland.isAwake && scene.garland.pointer == nil && scene.snow.pointer == nil)

        // The windows are gone: their banks' layers go with them.
        scene.setWindows([], elapsed: 0.25)
        scene.advance(by: 1.0 / 30, pointer: nil)
        #expect(banks.sublayers?.count == 1)

        // The Dock gets a bank like a window's.
        scene.setDock(CGRect(x: 250, y: 522, width: 300, height: 78))
        scene.setWindows([], elapsed: 0.25)
        #expect(scene.snow.ledge(for: SnowMotion.dockID) != nil)
        #expect(banks.sublayers?.contains { $0.position == CGPoint(x: 250, y: 78) } == true)

        scene.configure(effects: [.garland, .snow], reduceMotion: true)
        #expect(scene.snow.flakes.isEmpty && scene.snow.ledges.count == 1 && scene.snow.floor.fullness > 0.4)
        #expect(flakes.sublayers?.allSatisfy(\.isHidden) ?? true)
        let floor = scene.snow.floor.depth
        scene.setWindows([Self.window], elapsed: 0.25)
        scene.advance(by: 1, pointer: CGPoint(x: bulb.x, y: bulb.y + 30))
        #expect(scene.snow.floor.depth == floor && scene.snow.ledges.count == 1 && scene.garland.lightTime == 0)
        scene.setDock(nil)
        #expect(scene.snow.ledges.isEmpty && scene.snow.floor.fullness > 0.7)

        scene.configure(effects: [], reduceMotion: false)
        #expect(scene.garland.nodes.isEmpty && scene.snow.floor.isEmpty)
        #expect(garland.sublayers == nil && banks.sublayers == nil)
    }

    @MainActor @Test func overlayIsInertUntilAnEffectIsOn() {
        var asked = 0
        let overlay = SeasonalDesktopOverlay(
            windows: {
                asked += 1
                return []
            },
            dock: {
                asked += 1
                return nil
            }
        )
        overlay.update(effects: [])
        #expect(overlay.windowNumbers.isEmpty)
        #expect(asked == 0)
    }

    @Test func aFailedDockReadingKeepsTheLastFrameUntilSeveralFailInARow() {
        var memory = SeasonalDockMemory()
        let frame = CGRect(x: 410, y: 0, width: 908, height: 78)
        #expect(memory.take(nil) == nil)
        #expect(memory.take(frame) == frame)
        // A busy or relaunching Dock: the frame stays for two failed readings and goes with the third.
        #expect(memory.take(nil) == frame && memory.take(nil) == frame)
        #expect(SeasonalDockMemory.patience == 3 && memory.take(nil) == nil && memory.frame == nil)
        // A good reading in between starts the count again, and a changed frame applies at once.
        let wider = CGRect(x: 370, y: 0, width: 988, height: 78)
        #expect(memory.take(frame) == frame)
        #expect(memory.take(nil) == frame && memory.take(nil) == frame)
        #expect(memory.take(wider) == wider)
        #expect(memory.take(nil) == wider && memory.take(nil) == wider && memory.take(nil) == nil)
    }

    @MainActor @Test func windowsAreReadFastOnlyForSnow() {
        typealias Overlay = SeasonalDesktopOverlay
        #expect(Overlay.windowPollInterval(snow: true, windowsAreMoving: false, buttonIsHeld: false) == Overlay.idlePoll)
        #expect(Overlay.windowPollInterval(snow: true, windowsAreMoving: false, buttonIsHeld: true) == Overlay.heldPoll)
        #expect(Overlay.windowPollInterval(snow: true, windowsAreMoving: true, buttonIsHeld: false) == 0)
        #expect(Overlay.windowPollInterval(snow: true, windowsAreMoving: true, buttonIsHeld: true) == 0)
        // The garland alone needs the list only to know where the pointer is over a window.
        for moving in [false, true] {
            for held in [false, true] {
                #expect(Overlay.windowPollInterval(snow: false, windowsAreMoving: moving, buttonIsHeld: held) == 0.25)
            }
        }

        // And a moving window does not ask for 60 frames a second when there is no snow to shake.
        let scene = SeasonalDesktopScene(geometry: .init(size: Self.screen, barHeight: 30, scale: 2), seed: 3)
        scene.configure(effects: [.garland], reduceMotion: false)
        scene.setWindows([Self.window], elapsed: 0.25)
        scene.advance(by: Self.frame, pointer: nil)
        scene.setWindows([SeasonalDesktopWindow(id: 7, frame: Self.window.frame.offsetBy(dx: 40, dy: 0))], elapsed: Self.frame)
        #expect(scene.windowsAreMoving && !scene.wantsFullFrameRate)
        scene.configure(effects: [.garland, .snow], reduceMotion: false)
        scene.setWindows([Self.window], elapsed: 0.25)
        #expect(scene.windowsAreMoving && scene.wantsFullFrameRate)
    }

    @MainActor @Test func theDockIsReadOnATimerOnlyForStaticSnow() {
        typealias Overlay = SeasonalDesktopOverlay
        #expect(Overlay.readsDockOnTimer(effects: [.snow], reduceMotion: true, displayIsAsleep: false))
        #expect(Overlay.readsDockOnTimer(effects: [.garland, .snow], reduceMotion: true, displayIsAsleep: false))
        // With motion the display link reads it; without snow nothing lies on it; asleep nobody looks.
        #expect(!Overlay.readsDockOnTimer(effects: [.snow], reduceMotion: false, displayIsAsleep: false))
        #expect(!Overlay.readsDockOnTimer(effects: [.garland], reduceMotion: true, displayIsAsleep: false))
        #expect(!Overlay.readsDockOnTimer(effects: [], reduceMotion: true, displayIsAsleep: false))
        #expect(!Overlay.readsDockOnTimer(effects: [.snow], reduceMotion: true, displayIsAsleep: true))
    }

    @Test @MainActor func globalFramesBecomeScreenLocalTopLeftCoordinates() {
        let screen = CGRect(x: 1512, y: -200, width: 1920, height: 1080)
        #expect(SeasonalDesktopOverlay.local(CGRect(x: 1600, y: 500, width: 800, height: 300), in: screen)
            == CGRect(x: 88, y: 80, width: 800, height: 300))
        #expect(SeasonalDesktopOverlay.local(CGRect(x: 100, y: 100, width: 800, height: 300), in: screen) == nil)
    }

    private struct SeededRandom: RandomNumberGenerator {
        private var state: UInt64 = 17

        mutating func next() -> UInt64 {
            state = state &* 2_862_933_555_777_941_757 &+ 3_037_000_493
            return state
        }
    }
}
