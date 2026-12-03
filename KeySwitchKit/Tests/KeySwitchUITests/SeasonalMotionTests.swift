import AppKit
import Testing
@testable import KeySwitchUI

struct SeasonalMotionTests {
    private static let frame = 1.0 / 60
    private static let screen = CGSize(width: 800, height: 600)
    private static let window = CGRect(x: 200, y: 200, width: 400, height: 250)

    private static func snowfall() -> SnowMotion {
        var snow = SnowMotion()
        snow.reset(size: screen, top: 30, floorY: 560)
        return snow
    }

    /// Steps the snow at 30 fps, reporting the windows four times a second like the overlay does.
    private static func run(
        _ snow: inout SnowMotion, seconds: Double, windows: [CGRect], random: inout SeededRandom
    ) {
        for step in 0..<Int(seconds * 30) {
            if step % 8 == 0 { snow.setObstacles(windows, random: &random) }
            snow.step(seconds: 1.0 / 30, random: &random)
        }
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
        #expect(snow.flakes.allSatisfy { $0.terminalSpeed >= 20 && $0.terminalSpeed <= 60 })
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
        let size = CGSize(width: 1512, height: 982)
        snow.reset(size: size, top: 37, floorY: 904)
        snow.prewarm(random: &random)
        #expect(snow.flakes.count == 371)
        #expect(snow.flakes.allSatisfy { $0.position.y >= 0 && $0.position.y <= 904 })
        var most = 0
        for _ in 0..<(40 * 30) {
            snow.step(seconds: 1.0 / 30, random: &random)
            most = max(most, snow.flakes.count)
        }
        #expect(most <= 371 + SnowMotion.extraFlakes)
        #expect(snow.flakes.count > 250)
    }

    @Test func snowSettlesOnAWindowEdgeAndOnTheFloor() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 8, windows: [Self.window], random: &random)
        let young = try #require(snow.ledges.first)
        #expect(snow.ledges.count == 1)
        #expect(young.baseline == 200 && young.originX == 200 && young.width == 400)
        #expect(young.fullness > 0.01 && young.fullness < 0.4)

        Self.run(&snow, seconds: 100, windows: [Self.window], random: &random)
        let ledge = try #require(snow.ledges.first)
        // The same window keeps the same bank.
        #expect(ledge.id == young.id)
        #expect(ledge.fullness > 0.6)
        #expect(snow.floor.fullness > 0.5)
        #expect(snow.floor.baseline == 560 && snow.floor.width == 800)
        for (bank, cap) in [(ledge, SnowMotion.maxLedgeDepth), (snow.floor, SnowMotion.maxFloorDepth)] {
            #expect(bank.maxDepth == cap)
            #expect((bank.depth.max() ?? 0) > 0.5 * cap)
            #expect(bank.depth.indices.allSatisfy { bank.depth[$0] >= 0 && bank.depth[$0] <= bank.limit[$0] })
            #expect(bank.limit.allSatisfy { $0 <= cap })
            // Rounded shoulders: little at the very ends.
            #expect((bank.limit.first ?? 1) < 0.6 * cap && (bank.limit.last ?? 1) < 0.6 * cap)
            #expect(Self.respectsAngleOfRepose(bank, tolerance: 0.15))
        }
        // Nothing lies beside the window.
        #expect(ledge.depth(at: 190) == 0 && ledge.depth(at: 610) == 0)
        #expect(!ledge.isOpen(at: 190) && ledge.isOpen(at: 400))
        // Flakes are still falling in front of the window: not everything stops at its edge.
        #expect(snow.flakes.contains { Self.window.insetBy(dx: 20, dy: 20).contains($0.position) })
    }

    @Test func aStretchCoveredByAWindowInFrontGetsNoSnow() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        let front = CGRect(x: 400, y: 100, width: 300, height: 300)
        Self.run(&snow, seconds: 70, windows: [front, Self.window], random: &random)
        #expect(snow.ledges.count == 2)
        let onFront = try #require(snow.ledges.first { $0.baseline == 100 })
        let onBack = try #require(snow.ledges.first { $0.baseline == 200 })
        #expect(onFront.isOpen.allSatisfy { $0 } && onFront.fullness > 0.4)

        // The back window's edge runs from 200 to 600; the front window hides it from 400 on.
        #expect(onBack.depth(at: 300) > 1)
        for bin in onBack.depth.indices where onBack.center(of: bin) > 400 {
            #expect(!onBack.isOpen[bin] && onBack.limit[bin] == 0 && onBack.depth[bin] == 0)
        }
        #expect(!onBack.isOpen(at: 500) && onBack.isOpen(at: 300))
        // The open stretch ends in a shoulder at the front window, not in a cliff.
        let lastOpen = try #require(onBack.isOpen.lastIndex(of: true))
        #expect(onBack.limit[lastOpen] < 0.6 * SnowMotion.maxLedgeDepth)

        // The front window goes away: the back window keeps its bank and may now collect snow all along.
        let depth = onBack.depth(at: 300)
        snow.setObstacles([Self.window], random: &random)
        let uncovered = try #require(snow.ledges.first)
        #expect(snow.ledges.count == 1 && uncovered.id == onBack.id)
        #expect(uncovered.depth(at: 300) == depth)
        #expect(uncovered.isOpen(at: 500) && uncovered.depth(at: 500) == 0)
        Self.run(&snow, seconds: 40, windows: [Self.window], random: &random)
        #expect((snow.ledges.first?.depth(at: 500) ?? 0) > 0.5)

        // And when it is covered again, the snow under the front window is gone.
        snow.setObstacles([front, Self.window], random: &random)
        let covered = try #require(snow.ledges.first { $0.baseline == 200 })
        #expect(covered.depth(at: 500) == 0 && covered.depth(at: 300) > 1)

        // A window hidden along its whole top edge, one under the menu bar and one too narrow get no bank.
        snow.setObstacles([
            CGRect(x: 100, y: 150, width: 600, height: 300), Self.window,
            CGRect(x: 0, y: 30, width: 800, height: 500), CGRect(x: 20, y: 300, width: 40, height: 100),
        ], random: &random)
        #expect(snow.ledges.map(\.baseline) == [150])
    }

    @Test func snowLeavesAnEdgeThatMovedOrVanished() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 70, windows: [Self.window], random: &random)
        let bank = try #require(snow.ledges.first)
        let lying = bank.area
        let airborne = snow.flakes.count
        let floorBefore = snow.floor.area
        #expect(lying > 300)

        // The window is dragged 60 pt to the right.
        let moved = Self.window.offsetBy(dx: 60, dy: 0)
        snow.setObstacles([moved], random: &random)
        let fresh = try #require(snow.ledges.first)
        #expect(snow.ledges.count == 1)
        #expect(fresh.id != bank.id && fresh.originX == 260 && fresh.area == 0)

        // What lay on the old edge is in the air, where the edge was, carrying all of the snow.
        let shed = Array(snow.flakes[airborne...])
        #expect(shed.count >= 12 && shed.count <= SnowMotion.maxShed)
        #expect(shed.allSatisfy { $0.position.y <= 200 && $0.position.y >= 200 - SnowMotion.maxLedgeDepth })
        #expect(shed.allSatisfy { $0.position.x > 195 && $0.position.x < 605 })
        #expect(abs(shed.compactMap(\.snow).reduce(0, +) - lying) < 0.001)

        // It falls: some of it onto the window's new edge, the rest to the floor.
        snow.setObstacles([], random: &random)
        #expect(snow.ledges.isEmpty)
        let start = snow.flakes[airborne].position.y
        for _ in 0..<15 { snow.step(seconds: 1.0 / 30, random: &random) }
        #expect(snow.flakes.contains { $0.snow != nil && $0.position.y > start + 5 })
        Self.run(&snow, seconds: 30, windows: [], random: &random)
        #expect(!snow.flakes.contains { $0.snow != nil })
        #expect(snow.floor.area > floorBefore + 0.3 * lying)
    }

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

    @Test func sweepingABankRemovesSnowAndThrowsItIntoTheAir() throws {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 100, windows: [Self.window], random: &random)
        let ledge = try #require(snow.ledges.first)
        let floorBefore = snow.floor.depth
        let flakesBefore = snow.flakes.count
        #expect(ledge.depth(at: 400) > 1.5)

        // Resting on the bank does nothing.
        snow.movePointer(to: CGPoint(x: 340, y: 198), velocity: .zero, random: &random)
        snow.movePointer(to: CGPoint(x: 340, y: 198), velocity: .zero, random: &random)
        #expect(snow.ledges.first?.depth == ledge.depth)
        #expect(snow.flakes.count == flakesBefore)

        for x in stride(from: CGFloat(350), through: 450, by: 10) {
            snow.movePointer(to: CGPoint(x: x, y: 198), velocity: CGVector(dx: 600, dy: 0), random: &random)
        }
        let swept = try #require(snow.ledges.first)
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

        // The floor is swept the same way.
        snow.movePointer(to: nil, velocity: .zero, random: &random)
        for x in stride(from: CGFloat(100), through: 180, by: 10) {
            snow.movePointer(to: CGPoint(x: x, y: 558), velocity: CGVector(dx: 600, dy: 0), random: &random)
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

    @Test func reduceMotionSnowIsAStaticSmoothFloor() {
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
    }

    @Test func resetStartsOverAndLongFramesAreClamped() {
        var snow = Self.snowfall()
        var random = SeededRandom()
        Self.run(&snow, seconds: 20, windows: [Self.window], random: &random)
        #expect(!snow.flakes.isEmpty && snow.floor.area > 0 && !snow.ledges.isEmpty)
        snow.reset(size: CGSize(width: 400, height: 600), top: 30, floorY: 560)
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

    @MainActor @Test func sceneKeepsOneLayerPerFlakeAndOneGroupPerBank() throws {
        let geometry = SeasonalDesktopScene.Geometry(size: Self.screen, barHeight: 30, floorY: 560, scale: 2)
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
            if step % 8 == 0 { scene.setObstacles([Self.window]) }
            scene.advance(by: 1.0 / 30, pointer: CGPoint(x: 700, y: 500))
        }
        #expect(scene.snow.ledges.count == 1)
        #expect(banks.sublayers?.count == 2)
        let shown = flakes.sublayers?.filter { !$0.isHidden } ?? []
        #expect(shown.count == scene.snow.flakes.count)
        // Layers are y-up, the simulation y-down.
        let first = try #require(scene.snow.flakes.first)
        #expect(flakes.sublayers?.first?.position == CGPoint(x: first.position.x, y: 600 - first.position.y))
        #expect(!scene.wantsFullFrameRate)

        // A flick at the garland asks for the full frame rate until it hangs still again.
        let bulb = scene.garland.bulbs[3].position
        scene.advance(by: Self.frame, pointer: CGPoint(x: bulb.x - 12, y: bulb.y + 30))
        scene.advance(by: Self.frame, pointer: CGPoint(x: bulb.x + 12, y: bulb.y + 30))
        #expect(scene.wantsFullFrameRate)
        for _ in 0..<360 { scene.advance(by: Self.frame, pointer: nil) }
        #expect(!scene.wantsFullFrameRate)

        // The window closes: its bank's layers go with it.
        scene.setObstacles([])
        scene.advance(by: 1.0 / 30, pointer: nil)
        scene.advance(by: 1.0 / 30, pointer: nil)
        #expect(banks.sublayers?.count == 1)

        scene.configure(effects: [.garland, .snow], reduceMotion: true)
        #expect(scene.snow.flakes.isEmpty && scene.snow.ledges.isEmpty && scene.snow.floor.fullness > 0.7)
        #expect(flakes.sublayers?.allSatisfy(\.isHidden) ?? true)
        let floor = scene.snow.floor.depth
        scene.setObstacles([Self.window])
        scene.advance(by: 1, pointer: CGPoint(x: bulb.x, y: bulb.y + 30))
        #expect(scene.snow.floor.depth == floor && scene.snow.ledges.isEmpty && scene.garland.lightTime == 0)

        scene.configure(effects: [], reduceMotion: false)
        #expect(scene.garland.nodes.isEmpty && scene.snow.floor.isEmpty)
        #expect(garland.sublayers == nil && banks.sublayers == nil)
    }

    @MainActor @Test func overlayIsInertUntilAnEffectIsOn() {
        var asked = 0
        let overlay = SeasonalDesktopOverlay(windowFrames: {
            asked += 1
            return []
        })
        overlay.update(effects: [])
        #expect(overlay.windowNumbers.isEmpty)
        #expect(asked == 0)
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
