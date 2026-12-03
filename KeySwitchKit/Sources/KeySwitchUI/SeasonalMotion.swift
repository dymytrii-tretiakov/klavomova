import CoreGraphics
import Foundation

// Pure simulation for the desktop decoration. Coordinates are one screen's points with the origin at the top-left
// corner and y growing downwards; the overlay converts to and from AppKit's global space.

/// SplitMix64: small, seedable, and good enough for decoration.
struct SeasonalRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    init() {
        var system = SystemRandomNumberGenerator()
        state = system.next()
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

enum SeasonalMath {
    /// 1 at the centre, 0 at `radius`, with zero slope at both ends.
    static func falloff(_ distance: CGFloat, radius: CGFloat) -> CGFloat {
        guard distance < radius else { return 0 }
        let ratio = distance / radius
        let inner = 1 - ratio * ratio
        return inner * inner
    }

    static func smoothstep(_ value: CGFloat) -> CGFloat {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    static func distance(from point: CGPoint, toSegmentFrom start: CGPoint, to end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - start.x, point.y - start.y) }
        let along = min(1, max(0, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
        return hypot(point.x - start.x - along * dx, point.y - start.y - along * dy)
    }

    static func clamped(_ vector: CGVector, to limit: CGFloat) -> CGVector {
        let length = hypot(vector.dx, vector.dy)
        guard length > limit, length > 0 else { return vector }
        return CGVector(dx: vector.dx * limit / length, dy: vector.dy * limit / length)
    }
}

// MARK: - Garland

/// A string of lights: a Verlet rope hooked to the underside of the menu bar at regular spans, with bulbs hanging
/// from it as pendulums. The hook line is y = 0.
struct GarlandMotion {
    struct Bulb {
        /// Rope node the bulb hangs from.
        let node: Int
        var position: CGPoint
        fileprivate var previous: CGPoint
        /// 1 right after the pointer hit the bulb, fading out.
        var flash = 0.0
    }

    static let hookSpacing: CGFloat = 140
    static let inset: CGFloat = 8
    static let nodeSpacing: CGFloat = 9
    static let sag: CGFloat = 15
    static let stickLength: CGFloat = 8
    /// Distance from the rope node to the tip of the glass.
    static let bulbLength: CGFloat = 14.5
    static let pointerReach: CGFloat = 30
    static let glowReach: CGFloat = 44
    static let substep = 1.0 / 120
    static let maxFrame = 1.0 / 20
    static let iterations = 8
    /// Not physical: chosen so the bulbs swing with a period of about 0.7 s.
    static let gravity: CGFloat = 700
    /// Velocity decay rate, 1/s. An oscillation's amplitude decays at half this rate, so swings die in 2–3 s.
    static let drag = 3.2
    static let bulbMass: CGFloat = 1
    /// Velocity gained per point of pointer travel at zero distance, 1/s.
    static let pointerGain: CGFloat = 1.7
    /// The cable is light next to the bulbs, so the same brush moves it more.
    static let ropeGain: CGFloat = 4
    /// Share of the push that goes sideways, away from the pointer's path.
    static let aside: CGFloat = 0.6
    static let maxTravel: CGFloat = 40
    static let maxSpeed: CGFloat = 320
    static let programDuration = 8.0
    static let programCrossfade = 1.6

    private(set) var nodes: [CGPoint] = []
    private(set) var pinned: [Bool] = []
    private(set) var bulbs: [Bulb] = []
    private(set) var pointer: CGPoint?
    private(set) var lightTime = 0.0
    /// False while everything hangs still: the solver is skipped and nothing needs redrawing but the lights.
    private(set) var isAwake = false
    private var previous: [CGPoint] = []
    private var restLength: CGFloat = 0
    private var accumulator = 0.0
    private var calmFrames = 0

    mutating func resize(width: CGFloat) {
        nodes = []
        previous = []
        pinned = []
        bulbs = []
        pointer = nil
        accumulator = 0
        lightTime = 0
        isAwake = false
        calmFrames = 0
        let usable = width - 2 * Self.inset
        guard usable >= 40 else { return }

        let spans = max(1, Int((usable / Self.hookSpacing).rounded()))
        let span = usable / CGFloat(spans)
        // Segment counts of the form 3m + 4 put a bulb on every third node, mirrored within the span
        // and two nodes clear of each hook.
        let segments = stride(from: 4, through: 31, by: 3).min {
            abs(span / CGFloat($0) - Self.nodeSpacing) < abs(span / CGFloat($1) - Self.nodeSpacing)
        } ?? 4
        let sag = min(Self.sag, span * 0.11)
        // Arc length of a shallow parabola with the wanted sag; the slack is what lets the rope hang.
        var slack = 8 * sag * sag / (3 * span * span)

        // Every span hangs the same way, so one span is settled and then repeated along the bar.
        for local in 0...segments {
            let t = CGFloat(local) / CGFloat(segments)
            let point = CGPoint(x: CGFloat(local) * span / CGFloat(segments), y: 4 * sag * t * (1 - t))
            nodes.append(point)
            pinned.append(local == 0 || local == segments)
            if local % 3 == 2, local < segments - 1 {
                let hanging = CGPoint(x: point.x, y: point.y + Self.stickLength)
                bulbs.append(Bulb(node: local, position: hanging, previous: hanging))
            }
        }
        previous = nodes

        // Let the rope find its resting shape before anyone sees it. The bulbs' weight and the solver's residual
        // stretch both deepen the sag, and sag squared grows linearly with slack, so correct the slack until the
        // measured sag is the wanted one.
        for pass in 0..<5 {
            restLength = span * (1 + slack) / CGFloat(segments)
            for _ in 0..<260 { advance(retaining: 0.9) }
            guard pass < 4 else { break }
            let measured = nodes.map(\.y).max() ?? 0
            slack += 8 * (sag * sag - measured * measured) / (3 * span * span)
        }

        let spanNodes = nodes
        let spanBulbs = bulbs
        nodes = []
        pinned = []
        bulbs = []
        for index in 0..<spans {
            let offset = Self.inset + CGFloat(index) * span
            let first = nodes.count - (index == 0 ? 0 : 1)
            for (local, node) in spanNodes.enumerated() where index == 0 || local > 0 {
                nodes.append(CGPoint(x: node.x + offset, y: node.y))
                pinned.append(local == 0 || local == segments)
            }
            for bulb in spanBulbs {
                let position = CGPoint(x: bulb.position.x + offset, y: bulb.position.y)
                bulbs.append(Bulb(node: first + bulb.node, position: position, previous: position))
            }
        }
        freeze()
    }

    /// Moves the pointer. A moving pointer drags nearby rope and bulbs along: the impulse is proportional to the
    /// distance travelled, which is pointer velocity integrated over the time between samples.
    mutating func movePointer(to point: CGPoint?, reduceMotion: Bool) {
        let last = pointer
        pointer = point
        guard !reduceMotion, let point, let last else { return }
        let travel = CGVector(dx: point.x - last.x, dy: point.y - last.y)
        guard hypot(travel.dx, travel.dy) > 0 else { return }
        let push = SeasonalMath.clamped(travel, to: Self.maxTravel)
        let step = CGFloat(Self.substep)
        var hit = false

        for index in nodes.indices where !pinned[index] {
            guard let kick = Self.kick(on: nodes[index], from: last, to: point, push: push, gain: Self.ropeGain) else { continue }
            previous[index] = Self.kicked(position: nodes[index], previous: previous[index], by: kick, step: step)
            hit = true
        }
        for index in bulbs.indices {
            let bulb = bulbs[index]
            guard let kick = Self.kick(on: bulb.position, from: last, to: point, push: push, gain: Self.pointerGain) else { continue }
            bulbs[index].previous = Self.kicked(position: bulb.position, previous: bulb.previous, by: kick, step: step)
            bulbs[index].flash = min(1, bulb.flash + Double(hypot(kick.dx, kick.dy)) / 30)
            hit = true
        }
        if hit {
            isAwake = true
            calmFrames = 0
        }
    }

    mutating func step(seconds: Double) {
        guard !nodes.isEmpty else { return }
        let frame = min(max(seconds, 0), Self.maxFrame)
        lightTime += frame
        let fade = exp(-frame / 0.28)
        for index in bulbs.indices { bulbs[index].flash *= fade }
        guard isAwake else { return }

        // Fixed substeps keep the constraint solver's stiffness independent of the display's frame rate.
        accumulator += frame
        let retaining = CGFloat(exp(-Self.drag * Self.substep))
        while accumulator >= Self.substep - 1e-9 {
            accumulator -= Self.substep
            advance(retaining: retaining)
        }

        let fastestNode = nodes.indices.map { speed(ofNode: $0) }.max() ?? 0
        let fastestBulb = bulbs.indices.map { speed(ofBulb: $0) }.max() ?? 0
        calmFrames = max(fastestNode, fastestBulb) < 0.4 ? calmFrames + 1 : 0
        if calmFrames > 30 {
            freeze()
        }
    }

    /// 0 when the bulb hangs straight down, positive when it swings towards +x.
    func angle(ofBulb index: Int) -> CGFloat {
        let bulb = bulbs[index]
        let anchor = nodes[bulb.node]
        return atan2(bulb.position.x - anchor.x, bulb.position.y - anchor.y)
    }

    /// The lowest point of the glass when the bulb hangs along its stick.
    func tip(ofBulb index: Int) -> CGPoint {
        let anchor = nodes[bulbs[index].node]
        let angle = angle(ofBulb: index)
        return CGPoint(x: anchor.x + sin(angle) * Self.bulbLength, y: anchor.y + cos(angle) * Self.bulbLength)
    }

    func speed(ofBulb index: Int) -> CGFloat {
        let bulb = bulbs[index]
        return hypot(bulb.position.x - bulb.previous.x, bulb.position.y - bulb.previous.y) / CGFloat(Self.substep)
    }

    func speed(ofNode index: Int) -> CGFloat {
        hypot(nodes[index].x - previous[index].x, nodes[index].y - previous[index].y) / CGFloat(Self.substep)
    }

    /// How strongly the pointer lights the bulb up: 1 on the bulb, 0 from `glowReach` away.
    func emphasis(forBulb index: Int) -> Double {
        guard let pointer else { return 0 }
        let position = bulbs[index].position
        return Double(SeasonalMath.falloff(hypot(pointer.x - position.x, pointer.y - position.y), radius: Self.glowReach))
    }

    /// 0…1, never dark. `steady` replaces the light show with a constant level (Reduce Motion).
    func brightness(ofBulb index: Int, steady: Bool) -> Double {
        let base = steady ? 0.78 : showLevel(for: index)
        let boost = max(0.9 * emphasis(forBulb: index), steady ? 0 : bulbs[index].flash)
        return base + (1 - base) * boost
    }

    private func showLevel(for index: Int) -> Double {
        let slot = Int(lightTime / Self.programDuration)
        let local = lightTime - Double(slot) * Self.programDuration
        let current = programLevel(slot % 3, index: index)
        let fadeStart = Self.programDuration - Self.programCrossfade
        guard local > fadeStart else { return current }
        let blend = Double(SeasonalMath.smoothstep(CGFloat((local - fadeStart) / Self.programCrossfade)))
        return current + (programLevel((slot + 1) % 3, index: index) - current) * blend
    }

    private func programLevel(_ program: Int, index: Int) -> Double {
        let time = lightTime
        switch program {
        case 0:
            // Independent twinkle: every bulb has its own rate and phase.
            let rate = 1.5 + 1.2 * (Double(index) * 0.618).truncatingRemainder(dividingBy: 1)
            let wave = (1 + sin(time * rate + Double(index) * 2.399)) / 2
            return 0.34 + 0.66 * wave * wave
        case 1:
            // Chase: a bright crest travelling along the string.
            let wave = (1 + cos(2 * .pi * (Double(index) / 5 - time * 0.55))) / 2
            return 0.3 + 0.7 * wave * wave
        default:
            // Odd and even bulbs breathe in opposition.
            let wave = (1 + sin(time * 2.1 + (index.isMultiple(of: 2) ? 0 : .pi))) / 2
            return 0.32 + 0.68 * wave
        }
    }

    /// Velocity a point gains from the pointer travelling from `last` to `point`.
    private static func kick(on position: CGPoint, from last: CGPoint, to point: CGPoint, push: CGVector, gain: CGFloat) -> CGVector? {
        // Measured against the travelled segment, so a fast flick with sparse samples cannot jump over the rope.
        let dx = point.x - last.x
        let dy = point.y - last.y
        let along = min(1, max(0, ((position.x - last.x) * dx + (position.y - last.y) * dy) / (dx * dx + dy * dy)))
        let away = CGVector(dx: position.x - last.x - along * dx, dy: position.y - last.y - along * dy)
        let distance = hypot(away.dx, away.dy)
        let weight = SeasonalMath.falloff(distance, radius: pointerReach) * gain
        guard weight > 0 else { return nil }
        // Besides dragging things along, a passing pointer shoves them aside like a bow wave. Without this a
        // sweep along the cable could never lift it: an inextensible rope has almost no give lengthwise.
        let shove = distance > 0.5 ? aside * hypot(push.dx, push.dy) / distance : 0
        return CGVector(dx: (push.dx + away.dx * shove) * weight, dy: (push.dy + away.dy * shove) * weight)
    }

    private static func kicked(position: CGPoint, previous: CGPoint, by kick: CGVector, step: CGFloat) -> CGPoint {
        // Verlet stores velocity as (position - previous) / step, so an impulse moves `previous` backwards.
        let velocity = SeasonalMath.clamped(
            CGVector(dx: (position.x - previous.x) / step + kick.dx, dy: (position.y - previous.y) / step + kick.dy),
            to: maxSpeed
        )
        return CGPoint(x: position.x - velocity.dx * step, y: position.y - velocity.dy * step)
    }

    private mutating func freeze() {
        previous = nodes
        for index in bulbs.indices { bulbs[index].previous = bulbs[index].position }
        isAwake = false
        calmFrames = 0
        accumulator = 0
    }

    private mutating func advance(retaining: CGFloat) {
        let step = CGFloat(Self.substep)
        let fall = Self.gravity * step * step
        for index in nodes.indices where !pinned[index] {
            let position = nodes[index]
            nodes[index] = CGPoint(
                x: position.x + (position.x - previous[index].x) * retaining,
                y: position.y + (position.y - previous[index].y) * retaining + fall
            )
            previous[index] = position
        }
        for index in bulbs.indices {
            let position = bulbs[index].position
            bulbs[index].position = CGPoint(
                x: position.x + (position.x - bulbs[index].previous.x) * retaining,
                y: position.y + (position.y - bulbs[index].previous.y) * retaining + fall
            )
            bulbs[index].previous = position
        }

        let bulbShare = 1 / (1 + Self.bulbMass)
        for _ in 0..<Self.iterations {
            for index in 0..<(nodes.count - 1) {
                let dx = nodes[index + 1].x - nodes[index].x
                let dy = nodes[index + 1].y - nodes[index].y
                let length = hypot(dx, dy)
                guard length > 0 else { continue }
                let error = (length - restLength) / length
                let firstShare: CGFloat = pinned[index] ? 0 : (pinned[index + 1] ? 1 : 0.5)
                let secondShare: CGFloat = pinned[index + 1] ? 0 : (pinned[index] ? 1 : 0.5)
                nodes[index].x += dx * error * firstShare
                nodes[index].y += dy * error * firstShare
                nodes[index + 1].x -= dx * error * secondShare
                nodes[index + 1].y -= dy * error * secondShare
            }
            for index in bulbs.indices {
                let node = bulbs[index].node
                let dx = bulbs[index].position.x - nodes[node].x
                let dy = bulbs[index].position.y - nodes[node].y
                let length = hypot(dx, dy)
                guard length > 0 else { continue }
                let error = (length - Self.stickLength) / length
                // The heavier side moves less.
                nodes[node].x += dx * error * (1 - bulbShare)
                nodes[node].y += dy * error * (1 - bulbShare)
                bulbs[index].position.x -= dx * error * bulbShare
                bulbs[index].position.y -= dy * error * bulbShare
            }
        }
        // The menu bar is solid: nothing swings up through it.
        for index in nodes.indices where !pinned[index] { nodes[index].y = max(0, nodes[index].y) }
        for index in bulbs.indices { bulbs[index].position.y = max(0, bulbs[index].position.y) }
    }
}

// MARK: - Snow

/// Snow lying on a horizontal edge as a height field: the top of a window or of the Dock, or the bottom of the
/// screen. A bank belongs to its edge. It is told where the edge went (`move`, `resize`) and answers with inertia:
/// the snow lags, slides, spills off the trailing end, breaks away when the edge is jerked, and hangs in the air
/// for a moment when the edge drops from under it. Whatever comes off is handed over as `crumbs`.
struct SnowBank {
    /// Snow that came off the bank and waits to become falling particles.
    struct Crumb {
        var position: CGPoint
        var velocity: CGVector
        /// pt²
        var area: CGFloat
        /// Whether it may land on an edge again, or falls past them all to the floor.
        var settles: Bool
    }

    static let nominalBinWidth: CGFloat = 4
    /// Length of the rounded shoulders at the ends of an edge without corners (the floor).
    static let taper: CGFloat = 12
    /// Depth difference between neighbouring bins beyond which snow slides downhill.
    static let maxSlope: CGFloat = 0.9
    /// Seconds in which sliding snow takes up the speed of the edge under it.
    static let grip: CGFloat = 0.06
    /// Smoothing of the edge's measured speed; window positions arrive in uneven steps.
    static let velocitySmoothing: CGFloat = 0.03
    /// Speed of the snow relative to its edge (pt/s) at which it starts to break away, and at which it all does.
    static let slipStart: CGFloat = 160
    static let slipFull: CGFloat = 560
    /// Share of the bank that breaks away per second at full slip.
    static let breakawayRate: CGFloat = 14
    /// How fast snow left in the air falls back onto its edge, pt/s². Far below real gravity on purpose: at real
    /// gravity the snow would never visibly leave a window dragged by hand.
    static let gravity: CGFloat = 2600
    /// A bank further than this above its edge falls apart into flakes.
    static let breakHeight: CGFloat = 18
    /// Sliding snow may pile up to this multiple of what a place normally holds; it packs down afterwards.
    static let overfill: CGFloat = 1.6
    /// An edge that went this far in one report (pt), or this fast (pt/s), was not dragged: it is simply
    /// somewhere else now and its snow stays behind.
    static let jump: CGFloat = 500
    static let jumpSpeed: CGFloat = 6000

    let id: Int
    /// Left end of the edge.
    private(set) var originX: CGFloat
    /// The y of the edge's flat part.
    private(set) var baseline: CGFloat
    private(set) var width: CGFloat
    let maxDepth: CGFloat
    /// Radius of the corners at both ends of the edge; 0 for an edge that ends at the screen's sides.
    let cornerRadius: CGFloat
    private(set) var depth: [CGFloat] = []
    /// What each place normally holds: nothing on the steep part of a corner, most on the flat.
    private(set) var limit: [CGFloat] = []
    /// How far below `baseline` the edge is under each bin: the corner arcs.
    private(set) var drop: [CGFloat] = []
    /// Stretches where something else is in front of the strip above the edge. Snow there is out of sight; it
    /// stays as it is and collects no more.
    private(set) var isCovered: [Bool] = []
    private(set) var binWidth = SnowBank.nominalBinWidth
    /// The snow's own velocity: `dx` lags the edge's while it slides, `dy` is its fall while it is in the air.
    private(set) var velocity = CGVector.zero
    private(set) var edgeVelocity = CGVector.zero
    /// Height of the snow above its edge after the edge dropped from under it.
    private(set) var lift: CGFloat = 0
    /// 0...1: how much an edge pushing upwards has pressed the snow together.
    private(set) var squash: CGFloat = 0
    /// False where the edge is too close to the menu bar or the floor to carry snow.
    var hasHeadroom = true
    private(set) var crumbs: [Crumb] = []
    /// Depth that has landed but not yet packed down into `depth`.
    private var settling: [CGFloat] = []
    private var sweepsForward = true

    init(
        id: Int = 0, originX: CGFloat = 0, baseline: CGFloat = 0, width: CGFloat = 0, maxDepth: CGFloat = 0,
        cornerRadius: CGFloat = 0
    ) {
        self.id = id
        self.originX = originX
        self.baseline = baseline
        self.width = width
        self.maxDepth = maxDepth
        self.cornerRadius = max(0, min(cornerRadius, width / 2 - 4))
        allocate()
    }

    private mutating func allocate() {
        let count = Int((width / Self.nominalBinWidth).rounded())
        guard count >= 6, maxDepth > 0 else {
            depth = []
            settling = []
            limit = []
            drop = []
            isCovered = []
            return
        }
        binWidth = width / CGFloat(count)
        depth = Array(repeating: 0, count: count)
        settling = depth
        limit = depth
        drop = depth
        isCovered = Array(repeating: false, count: count)
        for bin in 0..<count {
            let fromEnd = (CGFloat(min(bin, count - 1 - bin)) + 0.5) * binWidth
            let support: CGFloat
            if cornerRadius > 0 {
                let inward = max(0, cornerRadius - fromEnd)
                drop[bin] = cornerRadius - (cornerRadius * cornerRadius - inward * inward).squareRoot()
                // Nothing rests on the steep start of the arc; the bank reaches full depth where the edge is flat.
                support = SeasonalMath.smoothstep((fromEnd - 0.2 * cornerRadius) / (0.9 * cornerRadius))
            } else {
                // A quarter circle rather than a ramp: the ends read as rounded shoulders, not as points.
                let inward = 1 - min(1, fromEnd / Self.taper)
                support = (1 - inward * inward).squareRoot()
            }
            // The hills belong to the edge, so they travel with it.
            let x = (CGFloat(bin) + 0.5) * binWidth + CGFloat(abs(id) % 97) * 13
            let hills = 0.5 + 0.24 * sin(x / 17) + 0.17 * sin(x / 8 + 2) + 0.09 * sin(x / 5.3 + 4)
            limit[bin] = maxDepth * support * (0.42 + 0.58 * hills)
        }
    }

    var isEmpty: Bool { depth.isEmpty }

    /// Snow in the bank, pt².
    var area: CGFloat { depth.reduce(0, +) * binWidth }

    /// 0 for an empty bank, 1 for a full one.
    var fullness: CGFloat {
        let capacity = limit.reduce(0, +)
        return capacity > 0 ? depth.reduce(0, +) / capacity : 0
    }

    /// x of a bin's centre, in the screen's coordinates.
    func center(of bin: Int) -> CGFloat {
        originX + (CGFloat(bin) + 0.5) * binWidth
    }

    private func bin(at x: CGFloat) -> Int? {
        let bin = Int(((x - originX) / binWidth).rounded(.down))
        return depth.indices.contains(bin) ? bin : nil
    }

    /// Whether snow can come to rest at `x`: not on a corner's steep part, not out of sight.
    func isOpen(at x: CGFloat) -> Bool {
        guard hasHeadroom, let bin = bin(at: x) else { return false }
        return !isCovered[bin] && limit[bin] > 0.25
    }

    func isCovered(at x: CGFloat) -> Bool {
        bin(at: x).map { isCovered[$0] } ?? false
    }

    /// The y the snow at `x` rests on: the baseline, lower along the corner arcs, higher while the bank is in the
    /// air. Nil beside the edge.
    func rest(at x: CGFloat) -> CGFloat? {
        bin(at: x).map { baseline + drop[$0] - lift }
    }

    /// Depth at `x`, interpolated between bin centres; zero outside the edge.
    func depth(at x: CGFloat) -> CGFloat {
        let local = x - originX
        guard !depth.isEmpty, local > 0, local < width else { return 0 }
        let position = local / binWidth - 0.5
        let lower = Int(position.rounded(.down))
        let fraction = position - CGFloat(lower)
        let first = lower >= 0 ? depth[min(lower, depth.count - 1)] : 0
        let second = lower + 1 < depth.count ? depth[max(0, lower + 1)] : 0
        return first + (second - first) * fraction
    }

    /// Marks the stretches (x ranges in screen coordinates) where something else is in front of the strip above
    /// the edge.
    mutating func setCovered(_ ranges: [ClosedRange<CGFloat>]) {
        for bin in isCovered.indices {
            let left = originX + CGFloat(bin) * binWidth
            isCovered[bin] = ranges.contains { $0.lowerBound < left + binWidth && $0.upperBound > left }
        }
    }

    // MARK: Falling and lying snow

    /// Adds `area` (pt²) of snow around `x`, spread over eleven bins. Bins with more capacity collect faster, so a
    /// young bank is a row of mounds rather than a ruled line. The snow packs down over the next moments
    /// (`settle`) instead of popping up at once.
    mutating func deposit(area: CGFloat, at x: CGFloat) {
        guard hasHeadroom, let bin = bin(at: x) else { return }
        for offset in -5...5 {
            let target = bin + offset
            guard depth.indices.contains(target), !isCovered[target] else { continue }
            let exposure = limit[target] / maxDepth
            settling[target] += area * CGFloat(6 - abs(offset)) / 36 / binWidth * exposure * exposure
        }
    }

    /// Moves landed snow into the bank; what does not fit is lost. Snow piled above what a place holds packs down.
    mutating func settle(seconds: CGFloat) {
        let share = 1 - exp(-seconds / 0.45)
        let packing = 1 - exp(-seconds / 0.6)
        for bin in depth.indices {
            if settling[bin] > 0 {
                let moved = settling[bin] * share
                settling[bin] -= moved
                depth[bin] = max(depth[bin], min(limit[bin], depth[bin] + moved))
            }
            if depth[bin] > limit[bin] { depth[bin] -= (depth[bin] - limit[bin]) * packing }
        }
    }

    /// One avalanche pass: wherever neighbours differ by more than `maxSlope`, half of the excess slides to the
    /// lower bin (as far as it has room). A little diffusion below the threshold rounds off single-bin noise.
    mutating func relax(seconds: CGFloat) {
        guard depth.count > 1 else { return }
        let diffusion = min(0.2, 0.25 * seconds)
        // Alternating the sweep direction keeps avalanches from drifting to one side.
        for step in 0..<(depth.count - 1) {
            let index = sweepsForward ? step : depth.count - 2 - step
            let difference = depth[index] - depth[index + 1]
            let high = difference > 0 ? index : index + 1
            let low = difference > 0 ? index + 1 : index
            // Nothing flows across the line where a cover begins: what is out of sight stays as it is.
            guard isCovered[index] == isCovered[index + 1] else { continue }
            let wanted = max((abs(difference) - Self.maxSlope) / 2, abs(difference) * diffusion)
            let moved = min(wanted, limit[low] - depth[low], depth[high])
            guard moved > 0 else { continue }
            depth[high] -= moved
            depth[low] += moved
        }
        sweepsForward.toggle()
    }

    /// Slow melting, so that a full bank always has room for fresh snow.
    mutating func melt(seconds: CGFloat, timeConstant: CGFloat) {
        let keep = exp(-seconds / timeConstant)
        for bin in depth.indices { depth[bin] *= keep }
    }

    /// Melts only what is under a cover; for a cover one can see through.
    mutating func meltCovered(seconds: CGFloat, timeConstant: CGFloat) {
        let keep = exp(-seconds / timeConstant)
        for bin in depth.indices where isCovered[bin] {
            depth[bin] *= keep
            settling[bin] = 0
        }
    }

    /// Removes up to `amount` of depth along the stretch between `start` and `end`, fading out over `radius`
    /// beyond it, and returns the removed area (pt²).
    mutating func brush(from start: CGFloat, to end: CGFloat, radius: CGFloat, amount: CGFloat) -> CGFloat {
        var removed: CGFloat = 0
        for bin in depth.indices where depth[bin] > 0 {
            let x = center(of: bin)
            let weight = SeasonalMath.falloff(max(0, min(start, end) - x, x - max(start, end)), radius: radius)
            guard weight > 0 else { continue }
            let taken = min(depth[bin], amount * weight)
            depth[bin] -= taken
            removed += taken * binWidth
        }
        return removed
    }

    mutating func fill(fraction: CGFloat) {
        for bin in depth.indices { depth[bin] = isCovered[bin] ? 0 : limit[bin] * fraction }
    }

    // MARK: A moving edge

    /// Puts the bank on an edge without any of the physics of getting there.
    mutating func place(originX x: CGFloat, baseline y: CGFloat) {
        originX = x
        baseline = y
        velocity = .zero
        edgeVelocity = .zero
        lift = 0
        squash = 0
    }

    /// The edge is now at `x`, `y`, having got there in `elapsed` seconds.
    mutating func move(originX x: CGFloat, baseline y: CGFloat, elapsed: CGFloat) {
        let delta = CGVector(dx: x - originX, dy: y - baseline)
        let seconds = max(elapsed, 1.0 / 240)
        let distance = hypot(delta.dx, delta.dy)
        guard distance <= Self.jump, distance / seconds <= Self.jumpSpeed else {
            velocity = .zero
            loosen(fraction: 1, kick: 0, settles: true)
            place(originX: x, baseline: y)
            return
        }
        originX = x
        baseline = y
        let follow = 1 - exp(-seconds / Self.velocitySmoothing)
        edgeVelocity.dx += (delta.dx / seconds - edgeVelocity.dx) * follow
        edgeVelocity.dy += (delta.dy / seconds - edgeVelocity.dy) * follow
        guard !depth.isEmpty else { return }

        // Friction pulls the snow's speed towards the edge's with time constant `grip`. Integrating that over the
        // interval gives how far the snow really travelled; the difference to the edge's travel is how far it
        // slid along the edge. Using the edge's reported travel, not its smoothed speed, keeps the sum exact.
        let slip = velocity.dx - edgeVelocity.dx
        let blend = 1 - exp(-seconds / Self.grip)
        velocity.dx = edgeVelocity.dx + slip * (1 - blend)
        slide(by: edgeVelocity.dx * seconds + slip * Self.grip * blend - delta.dx)

        // Fast slipping tears the snow loose. The slip decays within the interval, so sample it.
        var exposure: CGFloat = 0
        for sample in 0..<4 {
            let time = (CGFloat(sample) + 0.5) / 4 * seconds
            let speed = abs(slip) * exp(-time / Self.grip)
            exposure += SeasonalMath.smoothstep((speed - Self.slipStart) / (Self.slipFull - Self.slipStart)) * seconds / 4
        }
        if exposure > 0 {
            loosen(
                fraction: 1 - exp(-Self.breakawayRate * exposure), kick: 40 + 0.15 * min(abs(slip), 700), settles: false
            )
        }
        shiftVertically(by: delta.dy)
    }

    /// The edge changed its length. The snow stays where it is on the screen; what is no longer above the edge,
    /// or sits where a corner is now, comes off.
    mutating func resize(originX x: CGFloat, baseline y: CGFloat, width newWidth: CGFloat, elapsed: CGFloat) {
        let old = self
        let rise = y - baseline
        originX = x
        baseline = y
        width = newWidth
        allocate()
        velocity.dx = 0
        edgeVelocity = CGVector(dx: 0, dy: rise / max(elapsed, 1.0 / 240))
        for bin in depth.indices {
            depth[bin] = min(old.depth(at: center(of: bin)), limit[bin] * Self.overfill)
        }
        for bin in old.depth.indices where old.depth[bin] > 0.01 {
            let at = old.center(of: bin)
            let target = self.bin(at: at)
            let kept = target.map { min(old.depth[bin], limit[$0] * Self.overfill) } ?? 0
            let lost = old.depth[bin] - kept
            guard lost > 0.01 else { continue }
            crumbs.append(Crumb(
                position: CGPoint(x: at, y: old.baseline + old.drop[bin] - old.lift - kept - lost / 2),
                velocity: .zero, area: lost * old.binWidth, settles: target == nil
            ))
        }
        shiftVertically(by: rise)
    }

    private mutating func shiftVertically(by rise: CGFloat) {
        if rise > 0 {
            // The edge dropped; the snow is where it was.
            lift += rise
        } else if rise < 0 {
            if lift > 0 {
                lift = max(0, lift + rise)
                if lift == 0 { velocity.dy = 0 }
            }
            if lift == 0 { squash = max(squash, min(0.35, -edgeVelocity.dy / 2400)) }
        }
    }

    /// Moves the snow by `shift` points along its edge.
    private mutating func slide(by shift: CGFloat) {
        guard abs(shift) > 0.01 else { return }
        let count = depth.count
        let bins = shift / binWidth
        let whole = Int(bins.rounded(.down))
        let fraction = bins - CGFloat(whole)
        var moved = [CGFloat](repeating: 0, count: count)
        var spilled: CGFloat = 0
        for bin in 0..<count where depth[bin] > 0 {
            for (target, share) in [(bin + whole, 1 - fraction), (bin + whole + 1, fraction)] where share > 0 {
                if target >= 0, target < count {
                    moved[target] += depth[bin] * share
                } else {
                    spilled += depth[bin] * share
                }
            }
        }
        // What a place cannot hold is pushed on in the direction of the slide, which piles the snow up towards
        // the trailing end; what reaches the end falls off it.
        var carry: CGFloat = 0
        for step in 0..<count {
            let bin = shift > 0 ? step : count - 1 - step
            let total = moved[bin] + carry
            depth[bin] = min(total, limit[bin] * Self.overfill)
            carry = total - depth[bin]
        }
        spilled += carry
        guard spilled > 0 else { return }
        crumbs.append(Crumb(
            position: CGPoint(x: shift > 0 ? originX + width + 2 : originX - 2, y: baseline - lift + 4),
            velocity: CGVector(dx: velocity.dx, dy: -20), area: spilled * binWidth, settles: false
        ))
    }

    /// Turns `fraction` of the bank into crumbs that start with the snow's own velocity and `kick` upwards.
    private mutating func loosen(fraction: CGFloat, kick: CGFloat, settles: Bool) {
        guard fraction > 0 else { return }
        for bin in depth.indices {
            let column = depth[bin] + settling[bin]
            let taken = column * fraction
            guard taken > 0.005 else { continue }
            crumbs.append(Crumb(
                position: CGPoint(x: center(of: bin), y: baseline + drop[bin] - lift - column / 2),
                velocity: CGVector(dx: velocity.dx, dy: velocity.dy - kick), area: taken * binWidth, settles: settles
            ))
            depth[bin] -= depth[bin] * fraction
            settling[bin] -= settling[bin] * fraction
        }
    }

    /// The edge is gone: everything comes down.
    mutating func shedAll() {
        loosen(fraction: 1, kick: 0, settles: true)
    }

    mutating func takeCrumbs() -> [Crumb] {
        defer { crumbs.removeAll(keepingCapacity: true) }
        return crumbs
    }

    /// Lets snow in the air fall, pressed snow spring back, and snow without headroom vanish.
    mutating func advance(seconds: CGFloat) {
        if lift > 0 {
            velocity.dy += Self.gravity * seconds
            lift -= velocity.dy * seconds
            if lift <= 0 {
                lift = 0
                velocity.dy = 0
            } else if lift > Self.breakHeight {
                // Too far to land in one piece. The flakes may land on the edge again.
                loosen(fraction: 1, kick: 0, settles: true)
                lift = 0
                velocity.dy = 0
            }
        }
        squash *= exp(-seconds / 0.12)
        if !hasHeadroom { melt(seconds: seconds, timeConstant: 0.15) }
    }
}

/// Snow over one screen: falling flakes, a bank along the bottom of the screen, and banks on the top edges of the
/// windows and of the Dock it is told about. The layer that shows it is behind every window, so a window hides
/// whatever falls or lies behind it.
struct SnowMotion {
    struct Flake {
        var position: CGPoint
        var velocity: CGVector
        let radius: CGFloat
        let phase: CGFloat
        /// Lands on the first window edge it meets. The others fall on, behind the windows.
        let settles: Bool
        /// Snow (pt²) it carries, when that is not the regular amount for where it lands.
        var snow: CGFloat?
        /// 1 for a flake from the sky; more for a clump knocked off a bank, which falls rather than drifts.
        var weight: CGFloat = 1

        /// 0 for the smallest (far) flakes, 1 for the biggest (near) ones.
        var nearness: CGFloat { (radius - SnowMotion.minRadius) / (SnowMotion.maxRadius - SnowMotion.minRadius) }
        /// Bigger flakes read as nearer, so they fall faster.
        var terminalSpeed: CGFloat { (20 + 40 * nearness) * weight }
        var opacity: CGFloat { 0.55 + 0.4 * nearness }
    }

    static let floorID = -1
    static let dockID = -2
    static let minRadius: CGFloat = 0.8
    static let maxRadius: CGFloat = 2.6
    /// Mean radius of the regular flakes, see `makeFlake`.
    static let meanRadius: CGFloat = 1.52
    static let maxLedgeDepth: CGFloat = 9
    static let maxFloorDepth: CGFloat = 12
    static let minLedgeWidth: CGFloat = 60
    static let maxLedges = 24
    /// Corner radius assumed for every window. The real one is not in the window list: about 16 pt for a plain
    /// title bar and 26 pt with a toolbar on macOS 26. The layer is behind the window, so assuming too much only
    /// hides a little snow behind the corner, while assuming too little would leave snow lying on air.
    static let windowCornerRadius: CGFloat = 26
    static let pointerReach: CGFloat = 46
    static let gravity: CGFloat = 60
    static let maxFrame = 1.0 / 15
    static let maxTravel: CGFloat = 40
    static let maxFlakeSpeed: CGFloat = 190
    /// Fastest a clump leaves a moving window.
    static let maxShedSpeed: CGFloat = 900
    /// Flake velocity gained per point of pointer travel at zero distance, 1/s.
    static let pointerGain: CGFloat = 2.2
    static let brushRadius: CGFloat = 12
    /// Depth removed per point of pointer travel through a bank.
    static let brushRate: CGFloat = 0.3
    /// Snow area (pt²) each particle of swept-off or shed snow carries at least.
    static let sprayArea: CGFloat = 12
    /// Share of the flakes that land on window edges.
    static let settleShare = 0.45
    /// Seconds of undisturbed snowfall that fill the deepest places of an empty bank.
    static let fillTime = 80.0
    /// Fall speed assumed when turning the wanted number of flakes into a spawn rate, pt/s.
    static let typicalFallSpeed = 30.0
    /// Banks melt this slowly (seconds), so none grows forever and a full one keeps changing.
    static let meltTime: CGFloat = 300
    /// Particles allowed on top of the regular flake count.
    static let extraFlakes = 240
    /// Most particles one bank turns into at once; below that, their number follows the bank's volume.
    static let maxShed = 160
    /// Banks remembered for windows that left the screen together (another Space, a hidden application).
    static let maxParked = 48

    private(set) var flakes: [Flake] = []
    private(set) var floor = SnowBank()
    private(set) var ledges: [SnowBank] = []
    private(set) var pointer: CGPoint?
    private(set) var time = 0.0
    private(set) var size = CGSize.zero
    /// Bottom of the menu bar; no bank sits above it.
    private(set) var top: CGFloat = 0
    private var parked: [SnowBank] = []
    /// The Dock's platter while it carries a bank.
    private var dockFrame: CGRect?
    private var skyCredit = 0.0
    private var brushCredit: CGFloat = 0
    /// Loosened snow too little for a particle of its own.
    private var dust: CGFloat = 0

    static func flakeTarget(for size: CGSize) -> Int {
        min(380, max(60, Int(size.width * size.height / 4000)))
    }

    /// The slowly varying gust every flake leans into, pt/s.
    static func wind(at time: Double) -> CGFloat {
        CGFloat(8 * sin(0.21 * time) + 5 * sin(0.63 * time + 1.7) + 2 * sin(1.7 * time + 0.4))
    }

    /// The Dock's platter has a radius that grows with its size: about 22 pt for a 78 pt platter on macOS 27.
    /// Like the windows', it is taken rather too large, so the snow ends short of the corner, not past it.
    static func dockCornerRadius(for frame: CGRect) -> CGFloat {
        min(32, max(20, 0.34 * min(frame.width, frame.height)))
    }

    /// Starts over on a screen of `size` whose menu bar ends at `top`.
    mutating func reset(size: CGSize, top: CGFloat) {
        self = SnowMotion()
        self.size = size
        self.top = top
        floor = SnowBank(id: Self.floorID, originX: 0, baseline: size.height, width: size.width, maxDepth: Self.maxFloorDepth)
    }

    private var isActive: Bool { !floor.isEmpty && floor.baseline - top >= 60 }

    func ledge(for id: Int) -> SnowBank? {
        ledges.first { $0.id == id }
    }

    /// Sky flakes spawned per second.
    private var skyRate: Double {
        Double(Self.flakeTarget(for: size)) * Self.typicalFallSpeed / Double(floor.baseline)
    }

    /// Snow area a regular flake of mean radius adds to the bank it lands on, chosen so that an empty bank's
    /// deepest places fill in `fillTime`.
    private func regularArea(onLedge: Bool) -> CGFloat {
        let landingsPerPoint = CGFloat(skyRate) / size.width * (onLedge ? CGFloat(Self.settleShare) : 1)
        return (onLedge ? Self.maxLedgeDepth : Self.maxFloorDepth) / CGFloat(Self.fillTime) / landingsPerPoint
    }

    /// Fills the sky as if it had been snowing for a while, so the first frame is not empty.
    mutating func prewarm(random: inout some RandomNumberGenerator) {
        guard isActive else { return }
        flakes.removeAll()
        for _ in 0..<Self.flakeTarget(for: size) {
            var flake = makeFlake(random: &random)
            flake.position.y = CGFloat.random(in: 0...(floor.baseline - 4), using: &random)
            flake.velocity.dy = flake.terminalSpeed
            flakes.append(flake)
        }
    }

    /// The Dock as an edge snow can lie on, when it is on this screen and showing.
    private func usableDock(_ dock: CGRect?) -> CGRect? {
        guard let dock, dock.width >= 24, dock.minY < size.height - 8, dock.maxX > 0, dock.minX < size.width else { return nil }
        return dock
    }

    /// The floor under a Dock that stands on it holds no snow: the platter is glass, the snow would show through.
    private func floorCover(for dock: CGRect?) -> [ClosedRange<CGFloat>] {
        guard let dock, dock.maxY > floor.baseline - 16 else { return [] }
        return [dock.minX...dock.maxX]
    }

    private func dockBank(on dock: CGRect) -> SnowBank {
        SnowBank(
            id: Self.dockID, originX: dock.minX, baseline: dock.minY, width: dock.width, maxDepth: Self.maxLedgeDepth,
            cornerRadius: Self.dockCornerRadius(for: dock)
        )
    }

    /// Reduce Motion: no flakes, nothing on the windows, the floor and the Dock at a fixed smooth profile.
    mutating func settleStatic(dock: CGRect? = nil) {
        guard isActive else { return }
        flakes.removeAll()
        ledges.removeAll()
        parked.removeAll()
        pointer = nil
        let dock = usableDock(dock)
        dockFrame = nil
        if let dock {
            var bank = dockBank(on: dock)
            bank.fill(fraction: 0.8)
            if !bank.isEmpty { ledges = [bank] }
        }
        floor.setCovered(floorCover(for: dock))
        floor.fill(fraction: 0.8)
    }

    /// Tells the snow where the windows and the Dock's platter are, in this screen's coordinates, `elapsed`
    /// seconds after it was last told. A window keeps its bank for as long as it keeps its id: the bank moves and
    /// resizes with it. A bank whose window is gone comes down as falling snow.
    mutating func setWindows(
        _ windows: [SeasonalDesktopWindow], dock: CGRect? = nil, elapsed: Double, random: inout some RandomNumberGenerator
    ) {
        guard isActive else { return }
        let seconds = CGFloat(max(0, elapsed))
        let dock = usableDock(dock)
        var edges: [(id: Int, frame: CGRect, radius: CGFloat)] = []
        if let dock { edges.append((Self.dockID, dock, Self.dockCornerRadius(for: dock))) }
        for window in windows where window.id != Self.dockID && window.id != Self.floorID {
            edges.append((window.id, window.frame, Self.windowCornerRadius))
        }

        var previous: [Int: SnowBank] = [:]
        for bank in ledges { previous[bank.id] = bank }
        var kept: [SnowBank] = []
        var seen = Set<Int>()
        for edge in edges where kept.count < Self.maxLedges && edge.frame.width >= Self.minLedgeWidth {
            guard seen.insert(edge.id).inserted else { continue }
            let frame = edge.frame
            var bank: SnowBank
            if let known = previous.removeValue(forKey: edge.id) {
                bank = known
                if abs(bank.width - frame.width) > 0.5 {
                    bank.resize(originX: frame.minX, baseline: frame.minY, width: frame.width, elapsed: seconds)
                } else {
                    bank.move(originX: frame.minX, baseline: frame.minY, elapsed: seconds)
                }
            } else if let index = parked.firstIndex(where: { $0.id == edge.id && abs($0.width - frame.width) <= 0.5 }) {
                bank = parked.remove(at: index)
                bank.place(originX: frame.minX, baseline: frame.minY)
            } else {
                bank = SnowBank(
                    id: edge.id, originX: frame.minX, baseline: frame.minY, width: frame.width,
                    maxDepth: Self.maxLedgeDepth, cornerRadius: edge.radius
                )
            }
            guard !bank.isEmpty else { continue }
            bank.hasHeadroom = frame.minY >= top + Self.maxLedgeDepth + 2 && frame.minY <= floor.baseline - 24
            // The layer is behind every window, so any other window across the strip just above this edge hides
            // the snow there, whichever of the two is in front.
            bank.setCovered(edges.compactMap { other in
                other.id != edge.id && other.frame.minY < frame.minY - 1 && other.frame.maxY > frame.minY - 3
                    ? other.frame.minX...other.frame.maxX : nil
            })
            kept.append(bank)
        }
        ledges = kept
        dockFrame = kept.contains { $0.id == Self.dockID } ? dock : nil
        floor.setCovered(floorCover(for: dock))

        let gone = previous.values.sorted { $0.id < $1.id }
        if gone.count >= 2 {
            // Several windows leaving in the same instant were not closed one by one: the Space changed or an
            // application was hidden. Their snow waits for them instead of raining down on every switch.
            parked.append(contentsOf: gone)
            if parked.count > Self.maxParked { parked.removeFirst(parked.count - Self.maxParked) }
        } else {
            for var bank in gone {
                bank.shedAll()
                release(bank.takeCrumbs(), random: &random)
            }
        }
        releaseCrumbs(random: &random)
    }

    mutating func step(seconds: Double, random: inout some RandomNumberGenerator) {
        guard isActive else { return }
        let frame = min(max(seconds, 0), Self.maxFrame)
        let dt = CGFloat(frame)
        time += frame

        // Spawning at the rate at which flakes reach the floor keeps the sky at about the wanted count.
        let room = Self.flakeTarget(for: size) + Self.extraFlakes
        skyCredit += frame * skyRate
        while skyCredit >= 1 {
            skyCredit -= 1
            if flakes.count < room { flakes.append(makeFlake(random: &random)) }
        }

        let ledgeArea = regularArea(onLedge: true)
        let floorArea = regularArea(onLedge: false)
        let wind = Self.wind(at: time)
        let margin: CGFloat = 12
        // Backwards, because landed flakes are removed by swapping the last one into their place. That keeps
        // every other flake at its index, which is what lets a renderer reuse one layer per index.
        var index = flakes.count - 1
        while index >= 0 {
            var flake = flakes[index]
            let before = flake.position.y
            // Linear drag: vertical speed relaxes to the terminal speed, horizontal speed to the wind plus the
            // flake's own sway. Anything a pointer or a moving window added decays the same way.
            flake.velocity.dy += Self.gravity * flake.weight * flake.weight * (1 - flake.velocity.dy / flake.terminalSpeed) * dt
            let sway = (6 + 6 * flake.nearness) * sin(CGFloat(time) * (0.9 + 0.2 * flake.phase) + flake.phase)
            let carried = wind * (0.45 + 0.55 * flake.nearness) + sway
            flake.velocity.dx += (carried - flake.velocity.dx) * min(1, 2.4 * dt)
            flake.position.x += flake.velocity.dx * dt
            flake.position.y += flake.velocity.dy * dt
            if flake.position.x < -margin { flake.position.x += size.width + 2 * margin }
            if flake.position.x > size.width + margin { flake.position.x -= size.width + 2 * margin }

            var landed = false
            let scale = flake.radius / Self.meanRadius
            let x = flake.position.x
            if flake.velocity.dy > 0 {
                for ledge in ledges.indices {
                    // The Dock's platter is glass: everything lands on it, nothing falls on behind it.
                    let isDock = ledges[ledge].id == Self.dockID
                    // Only a flake that came from above the edge lands on it.
                    guard flake.settles || isDock, let rest = ledges[ledge].rest(at: x), before <= rest else { continue }
                    if ledges[ledge].isOpen(at: x) {
                        let surface = rest - ledges[ledge].depth(at: x) * (1 - ledges[ledge].squash)
                        guard flake.position.y >= surface else { continue }
                        ledges[ledge].deposit(area: flake.snow ?? ledgeArea * scale, at: x)
                        landed = true
                        break
                    } else if isDock, !ledges[ledge].isCovered(at: x), flake.position.y >= rest {
                        // On the platter's rounded shoulder, where nothing rests: it slides off out of sight.
                        landed = true
                        break
                    }
                }
            }
            if !landed, let dockFrame, dockFrame.contains(flake.position) {
                // Drifted in from the side.
                landed = true
            }
            if !landed, flake.position.y >= floor.baseline - floor.depth(at: x) {
                floor.deposit(area: flake.snow ?? floorArea * scale, at: x)
                landed = true
            }
            if landed {
                flakes.swapAt(index, flakes.count - 1)
                flakes.removeLast()
            } else {
                flakes[index] = flake
            }
            index -= 1
        }

        floor.settle(seconds: dt)
        floor.relax(seconds: dt)
        floor.melt(seconds: dt, timeConstant: Self.meltTime)
        floor.meltCovered(seconds: dt, timeConstant: 0.3)
        for ledge in ledges.indices {
            ledges[ledge].settle(seconds: dt)
            ledges[ledge].relax(seconds: dt)
            ledges[ledge].melt(seconds: dt, timeConstant: Self.meltTime)
            ledges[ledge].advance(seconds: dt)
        }
        releaseCrumbs(random: &random)
    }

    /// Whether any bank is still reacting to a move.
    var hasBanksInMotion: Bool {
        ledges.contains { $0.lift > 0 || abs($0.velocity.dx) > 1 || abs($0.edgeVelocity.dx) > 1 || $0.squash > 0.01 }
    }

    /// Moves the pointer. Travelling, it blows nearby flakes along and sweeps snow off any bank it passes through;
    /// `velocity` (pt/s) is what the swept-off snow is thrown with.
    mutating func movePointer(to point: CGPoint?, velocity: CGVector, random: inout some RandomNumberGenerator) {
        let last = pointer
        pointer = point
        guard isActive, let point, let last else { return }
        let travel = CGVector(dx: point.x - last.x, dy: point.y - last.y)
        let distance = hypot(travel.dx, travel.dy)
        guard distance > 0 else { return }
        let push = SeasonalMath.clamped(travel, to: Self.maxTravel)
        let reach = Self.pointerReach
        let box = CGRect(
            x: min(last.x, point.x) - reach, y: min(last.y, point.y) - reach,
            width: abs(point.x - last.x) + 2 * reach, height: abs(point.y - last.y) + 2 * reach
        )

        for index in flakes.indices where box.contains(flakes[index].position) {
            let gap = SeasonalMath.distance(from: flakes[index].position, toSegmentFrom: last, to: point)
            let weight = SeasonalMath.falloff(gap, radius: reach) * Self.pointerGain
            guard weight > 0 else { continue }
            flakes[index].velocity = SeasonalMath.clamped(
                CGVector(
                    dx: flakes[index].velocity.dx + push.dx * weight,
                    dy: flakes[index].velocity.dy + push.dy * weight
                ),
                to: max(Self.maxFlakeSpeed, hypot(flakes[index].velocity.dx, flakes[index].velocity.dy))
            )
        }

        let amount = Self.brushRate * min(distance, Self.maxTravel)
        let throwing = SeasonalMath.clamped(velocity, to: 420)
        let floorTop = floor.baseline - floor.depth(at: point.x)
        if point.y >= floorTop - 4 {
            let removed = floor.brush(from: last.x, to: point.x, radius: Self.brushRadius, amount: amount)
            throwSnow(area: removed, from: last.x, to: point.x, y: floorTop, velocity: throwing, lift: 30...80, random: &random)
        }
        for ledge in ledges.indices {
            guard let rest = ledges[ledge].rest(at: point.x) else { continue }
            let surface = rest - ledges[ledge].depth(at: point.x)
            guard point.y >= surface - 4, point.y <= rest + 4 else { continue }
            let removed = ledges[ledge].brush(from: last.x, to: point.x, radius: Self.brushRadius, amount: amount)
            throwSnow(area: removed, from: last.x, to: point.x, y: surface, velocity: throwing, lift: 20...60, random: &random)
        }
    }

    private mutating func throwSnow(
        area: CGFloat, from start: CGFloat, to end: CGFloat, y: CGFloat, velocity: CGVector,
        lift: ClosedRange<CGFloat>, random: inout some RandomNumberGenerator
    ) {
        guard area > 0 else { return }
        // Particles carry what was swept off, so the snow comes back where they land.
        brushCredit += area / Self.sprayArea
        let room = Self.flakeTarget(for: size) + Self.extraFlakes
        while brushCredit >= 1 {
            brushCredit -= 1
            guard flakes.count < room else { continue }
            let share = CGFloat.random(in: 0.25...0.6, using: &random)
            let thrown = SeasonalMath.clamped(
                CGVector(
                    dx: velocity.dx * share + CGFloat.random(in: -45...45, using: &random),
                    dy: min(0, velocity.dy * share) - CGFloat.random(in: lift, using: &random)
                ),
                to: Self.maxFlakeSpeed
            )
            flakes.append(Flake(
                position: CGPoint(
                    x: CGFloat.random(in: (min(start, end) - 5)...(max(start, end) + 5), using: &random),
                    y: y - CGFloat.random(in: 1...3, using: &random)
                ),
                velocity: thrown,
                radius: CGFloat.random(in: Self.minRadius...1.7, using: &random),
                phase: CGFloat.random(in: 0...(2 * .pi), using: &random),
                settles: true,
                snow: Self.sprayArea
            ))
        }
    }

    private mutating func releaseCrumbs(random: inout some RandomNumberGenerator) {
        for ledge in ledges.indices where !ledges[ledge].crumbs.isEmpty {
            release(ledges[ledge].takeCrumbs(), random: &random)
        }
    }

    /// Turns loosened snow into falling particles: as many as its volume asks for, placed where the snow was,
    /// starting with the velocity the snow had. Together they carry all of it.
    private mutating func release(_ crumbs: [SnowBank.Crumb], random: inout some RandomNumberGenerator) {
        let total = crumbs.reduce(0) { $0 + $1.area }
        guard total > 0 else { return }
        let room = Self.flakeTarget(for: size) + Self.extraFlakes - flakes.count
        let count = min(Int((total + dust) / Self.sprayArea), Self.maxShed, room)
        guard count > 0 else {
            dust = min(dust + total, Self.sprayArea)
            return
        }
        let share = (total + dust) / CGFloat(count)
        dust = 0
        var cursor = 0
        var passed = crumbs[0].area
        for index in 0..<count {
            // Stratified along the bank, so the particles are spread like the snow was.
            let target = (CGFloat(index) + CGFloat.random(in: 0..<1, using: &random)) / CGFloat(count) * total
            while passed < target, cursor < crumbs.count - 1 {
                cursor += 1
                passed += crumbs[cursor].area
            }
            let crumb = crumbs[cursor]
            let spread = 10 + 0.1 * hypot(crumb.velocity.dx, crumb.velocity.dy)
            flakes.append(Flake(
                position: CGPoint(
                    x: crumb.position.x + CGFloat.random(in: -2...2, using: &random),
                    y: crumb.position.y + CGFloat.random(in: -1.5...1.5, using: &random)
                ),
                velocity: SeasonalMath.clamped(
                    CGVector(
                        dx: crumb.velocity.dx + CGFloat.random(in: -spread...spread, using: &random),
                        dy: crumb.velocity.dy + CGFloat.random(in: -spread...(0.4 * spread), using: &random)
                    ),
                    to: Self.maxShedSpeed
                ),
                radius: CGFloat.random(in: Self.minRadius...2, using: &random),
                phase: CGFloat.random(in: 0...(2 * .pi), using: &random),
                settles: crumb.settles,
                snow: share,
                weight: CGFloat.random(in: 2.6...4.2, using: &random)
            ))
        }
    }

    private func makeFlake(random: inout some RandomNumberGenerator) -> Flake {
        // Raising the sample to 1.5 favours small flakes: there is more far snow than near snow.
        let sample = CGFloat.random(in: 0...1, using: &random)
        let radius = Self.minRadius + (Self.maxRadius - Self.minRadius) * sample * sample.squareRoot()
        var flake = Flake(
            position: CGPoint(
                x: CGFloat.random(in: -8...(size.width + 8), using: &random),
                y: -radius - CGFloat.random(in: 0...8, using: &random)
            ),
            velocity: CGVector(dx: Self.wind(at: time) * 0.5, dy: 0),
            radius: radius,
            phase: CGFloat.random(in: 0...(2 * .pi), using: &random),
            settles: Double.random(in: 0..<1, using: &random) < Self.settleShare
        )
        flake.velocity.dy = flake.terminalSpeed * CGFloat.random(in: 0.3...0.55, using: &random)
        return flake
    }
}
