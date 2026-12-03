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

/// Snow lying on a horizontal edge (a window's top or the floor) as a height field. `depth` never exceeds `limit`,
/// which is zero where another window covers the edge and tapers to zero at both ends of every open stretch.
struct SnowBank {
    static let nominalBinWidth: CGFloat = 4
    static let taper: CGFloat = 12
    /// Depth difference between neighbouring bins beyond which snow slides downhill.
    static let maxSlope: CGFloat = 0.9
    /// Open stretches narrower than this hold no snow.
    static let minOpenWidth: CGFloat = 28

    let id: Int
    /// Left end of the edge.
    let originX: CGFloat
    /// The y the snow lies on.
    let baseline: CGFloat
    let width: CGFloat
    let maxDepth: CGFloat
    private(set) var depth: [CGFloat] = []
    private(set) var limit: [CGFloat] = []
    private(set) var isOpen: [Bool] = []
    private(set) var binWidth = SnowBank.nominalBinWidth
    /// Depth that has landed but not yet packed down into `depth`.
    private var settling: [CGFloat] = []
    private var sweepsForward = true

    init(id: Int = 0, originX: CGFloat = 0, baseline: CGFloat = 0, width: CGFloat = 0, maxDepth: CGFloat = 0) {
        self.id = id
        self.originX = originX
        self.baseline = baseline
        self.width = width
        self.maxDepth = maxDepth
        let count = Int((width / Self.nominalBinWidth).rounded())
        guard count >= 6, maxDepth > 0 else { return }
        binWidth = width / CGFloat(count)
        depth = Array(repeating: 0, count: count)
        settling = depth
        limit = depth
        isOpen = Array(repeating: true, count: count)
        reshape()
    }

    var isEmpty: Bool { depth.isEmpty }

    var hasOpenBins: Bool { isOpen.contains(true) }

    /// Snow in the bank, pt².
    var area: CGFloat { depth.reduce(0, +) * binWidth }

    /// 0 for an empty bank, 1 for a full one.
    var fullness: CGFloat {
        let capacity = limit.reduce(0, +)
        return capacity > 0 ? depth.reduce(0, +) / capacity : 0
    }

    /// x of a bin's centre, in the field's coordinates.
    func center(of bin: Int) -> CGFloat {
        originX + (CGFloat(bin) + 0.5) * binWidth
    }

    func matches(originX: CGFloat, baseline: CGFloat, width: CGFloat) -> Bool {
        abs(self.originX - originX) < 0.5 && abs(self.baseline - baseline) < 0.5 && abs(self.width - width) < 0.5
    }

    /// Marks the stretches (x ranges in field coordinates) hidden by windows in front. Snow there is gone: it is
    /// under the other window now.
    mutating func setCovered(_ ranges: [ClosedRange<CGFloat>]) {
        var open = Array(repeating: true, count: depth.count)
        for bin in open.indices {
            let left = originX + CGFloat(bin) * binWidth
            open[bin] = !ranges.contains { $0.lowerBound < left + binWidth && $0.upperBound > left }
        }
        // Slivers between two windows are not worth a bank.
        var start = 0
        while start < open.count {
            guard open[start] else {
                start += 1
                continue
            }
            var end = start
            while end < open.count, open[end] { end += 1 }
            if CGFloat(end - start) * binWidth < Self.minOpenWidth {
                for bin in start..<end { open[bin] = false }
            }
            start = end
        }
        guard open != isOpen else { return }
        isOpen = open
        reshape()
    }

    /// Recomputes the capacity profile: gentle hills, rounded shoulders at both ends of every open stretch.
    private mutating func reshape() {
        var start = 0
        while start < isOpen.count {
            guard isOpen[start] else {
                limit[start] = 0
                depth[start] = 0
                settling[start] = 0
                start += 1
                continue
            }
            var end = start
            while end < isOpen.count, isOpen[end] { end += 1 }
            for bin in start..<end {
                let fromEdge = (CGFloat(min(bin - start, end - 1 - bin)) + 0.5) * binWidth
                // A quarter circle rather than a ramp: the ends read as rounded shoulders, not as points.
                let inward = 1 - min(1, fromEdge / Self.taper)
                let edge = (1 - inward * inward).squareRoot()
                let x = center(of: bin) + baseline * 0.37
                let hills = 0.5 + 0.24 * sin(x / 17) + 0.17 * sin(x / 8 + 2) + 0.09 * sin(x / 5.3 + 4)
                limit[bin] = maxDepth * edge * (0.42 + 0.58 * hills)
                depth[bin] = min(depth[bin], limit[bin])
            }
            start = end
        }
    }

    /// Whether snow can lie at `x`.
    func isOpen(at x: CGFloat) -> Bool {
        let bin = Int(((x - originX) / binWidth).rounded(.down))
        return isOpen.indices.contains(bin) && isOpen[bin]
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

    /// Adds `area` (pt²) of snow around `x`, spread over eleven bins. Bins with more capacity collect faster, so a
    /// young bank is a row of mounds rather than a ruled line. The snow packs down over the next moments
    /// (`settle`) instead of popping up at once.
    mutating func deposit(area: CGFloat, at x: CGFloat) {
        guard !depth.isEmpty else { return }
        let bin = Int(((x - originX) / binWidth).rounded(.down))
        for offset in -5...5 {
            let target = bin + offset
            guard depth.indices.contains(target) else { continue }
            let exposure = limit[target] / maxDepth
            settling[target] += area * CGFloat(6 - abs(offset)) / 36 / binWidth * exposure * exposure
        }
    }

    /// Moves landed snow into the bank. Whatever does not fit is lost.
    mutating func settle(seconds: CGFloat) {
        let share = 1 - exp(-seconds / 0.45)
        for bin in depth.indices where settling[bin] > 0 {
            let moved = settling[bin] * share
            settling[bin] -= moved
            depth[bin] = min(limit[bin], depth[bin] + moved)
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
        for bin in depth.indices { depth[bin] = limit[bin] * fraction }
    }
}

/// Snow over one screen: falling flakes, a bank on the floor (the top of the Dock area) and banks on the top edges
/// of the windows it is told about.
struct SnowMotion {
    struct Flake {
        var position: CGPoint
        var velocity: CGVector
        let radius: CGFloat
        let phase: CGFloat
        /// Lands on the first window edge it meets. The others fall past the windows, in front of them.
        let settles: Bool
        /// Snow (pt²) it carries, when that is not the regular amount for where it lands.
        var snow: CGFloat?

        /// 0 for the smallest (far) flakes, 1 for the biggest (near) ones.
        var nearness: CGFloat { (radius - SnowMotion.minRadius) / (SnowMotion.maxRadius - SnowMotion.minRadius) }
        /// Bigger flakes read as nearer, so they fall faster.
        var terminalSpeed: CGFloat { 20 + 40 * nearness }
        var opacity: CGFloat { 0.55 + 0.4 * nearness }
    }

    static let minRadius: CGFloat = 0.8
    static let maxRadius: CGFloat = 2.6
    /// Mean radius of the regular flakes, see `makeFlake`.
    static let meanRadius: CGFloat = 1.52
    static let maxLedgeDepth: CGFloat = 9
    static let maxFloorDepth: CGFloat = 12
    static let minLedgeWidth: CGFloat = 60
    static let maxLedges = 24
    static let pointerReach: CGFloat = 46
    static let gravity: CGFloat = 60
    static let maxFrame = 1.0 / 15
    static let maxTravel: CGFloat = 40
    static let maxFlakeSpeed: CGFloat = 190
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
    static let extraFlakes = 60
    /// Most particles one bank turns into when its window goes away.
    static let maxShed = 36

    private(set) var flakes: [Flake] = []
    private(set) var floor = SnowBank()
    private(set) var ledges: [SnowBank] = []
    private(set) var pointer: CGPoint?
    private(set) var time = 0.0
    private(set) var size = CGSize.zero
    /// Bottom of the menu bar; no bank sits above it.
    private(set) var top: CGFloat = 0
    private var skyCredit = 0.0
    private var brushCredit: CGFloat = 0
    private var nextBankID = 0

    static func flakeTarget(for size: CGSize) -> Int {
        min(380, max(60, Int(size.width * size.height / 4000)))
    }

    /// The slowly varying gust every flake leans into, pt/s.
    static func wind(at time: Double) -> CGFloat {
        CGFloat(8 * sin(0.21 * time) + 5 * sin(0.63 * time + 1.7) + 2 * sin(1.7 * time + 0.4))
    }

    /// Starts over on a screen of `size` whose menu bar ends at `top` and whose Dock area begins at `floorY`.
    mutating func reset(size: CGSize, top: CGFloat, floorY: CGFloat) {
        self = SnowMotion()
        self.size = size
        self.top = top
        floor = SnowBank(id: 0, originX: 0, baseline: floorY, width: size.width, maxDepth: Self.maxFloorDepth)
    }

    private var isActive: Bool { !floor.isEmpty && floor.baseline - top >= 60 }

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

    /// Reduce Motion: no flakes, nothing on the windows, the floor at a fixed smooth profile.
    mutating func settleStatic() {
        flakes.removeAll()
        ledges.removeAll()
        pointer = nil
        floor.fill(fraction: 0.8)
    }

    /// Tells the snow where the windows are: their frames in this screen's coordinates, front to back. A window
    /// whose top edge is where it was keeps its bank; stretches hidden by windows in front hold no snow; a bank
    /// whose edge moved or vanished comes down as falling snow.
    mutating func setObstacles(_ frames: [CGRect], random: inout some RandomNumberGenerator) {
        guard isActive else { return }
        var remaining = ledges
        var kept: [SnowBank] = []
        for (index, frame) in frames.enumerated() where kept.count < Self.maxLedges {
            let y = frame.minY
            let left = max(0, frame.minX)
            let right = min(size.width, frame.maxX)
            guard right - left >= Self.minLedgeWidth, y >= top + Self.maxLedgeDepth + 2, y <= floor.baseline - 24 else { continue }
            // A window in front hides the edge wherever it spans the edge's height.
            let covered = frames[..<index].compactMap { front in
                front.minY <= y + 0.5 && front.maxY > y + 0.5 && front.maxX > left && front.minX < right
                    ? front.minX...front.maxX : nil
            }
            var bank: SnowBank
            if let match = remaining.firstIndex(where: { $0.matches(originX: left, baseline: y, width: right - left) }) {
                bank = remaining.remove(at: match)
            } else {
                nextBankID += 1
                bank = SnowBank(id: nextBankID, originX: left, baseline: y, width: right - left, maxDepth: Self.maxLedgeDepth)
            }
            bank.setCovered(covered)
            if bank.hasOpenBins { kept.append(bank) }
        }
        for bank in remaining { shed(bank, random: &random) }
        ledges = kept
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
            // flake's own sway. Anything the pointer added decays the same way.
            flake.velocity.dy += Self.gravity * (1 - flake.velocity.dy / flake.terminalSpeed) * dt
            let sway = (6 + 6 * flake.nearness) * sin(CGFloat(time) * (0.9 + 0.2 * flake.phase) + flake.phase)
            let carried = wind * (0.45 + 0.55 * flake.nearness) + sway
            flake.velocity.dx += (carried - flake.velocity.dx) * min(1, 2.4 * dt)
            flake.position.x += flake.velocity.dx * dt
            flake.position.y += flake.velocity.dy * dt
            if flake.position.x < -margin { flake.position.x += size.width + 2 * margin }
            if flake.position.x > size.width + margin { flake.position.x -= size.width + 2 * margin }

            var landed = false
            let weight = flake.radius / Self.meanRadius
            if flake.settles, flake.velocity.dy > 0 {
                for ledge in ledges.indices {
                    let baseline = ledges[ledge].baseline
                    // Only a flake that came from above the edge lands on it; one already in front of the
                    // window keeps falling.
                    guard before <= baseline, flake.position.y >= baseline - ledges[ledge].maxDepth,
                          ledges[ledge].isOpen(at: flake.position.x),
                          flake.position.y >= baseline - ledges[ledge].depth(at: flake.position.x) else { continue }
                    ledges[ledge].deposit(area: flake.snow ?? ledgeArea * weight, at: flake.position.x)
                    landed = true
                    break
                }
            }
            if !landed, flake.position.y >= floor.baseline - floor.depth(at: flake.position.x) {
                floor.deposit(area: flake.snow ?? floorArea * weight, at: flake.position.x)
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
        for ledge in ledges.indices {
            ledges[ledge].settle(seconds: dt)
            ledges[ledge].relax(seconds: dt)
            ledges[ledge].melt(seconds: dt, timeConstant: Self.meltTime)
        }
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
                to: Self.maxFlakeSpeed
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
            let surface = ledges[ledge].baseline - ledges[ledge].depth(at: point.x)
            guard point.y >= surface - 4, point.y <= ledges[ledge].baseline + 4 else { continue }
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

    /// The bank's edge is gone: its snow comes down as a handful of particles instead of hanging in the air.
    private mutating func shed(_ bank: SnowBank, random: inout some RandomNumberGenerator) {
        let snowy = bank.depth.indices.filter { bank.depth[$0] > 0.3 }
        let room = Self.flakeTarget(for: size) + Self.extraFlakes - flakes.count
        let count = min(Self.maxShed, room, Int(bank.area / Self.sprayArea))
        guard count > 0, !snowy.isEmpty else { return }
        for _ in 0..<count {
            let bin = snowy[Int.random(in: 0..<snowy.count, using: &random)]
            flakes.append(Flake(
                position: CGPoint(
                    x: bank.center(of: bin) + CGFloat.random(in: -2...2, using: &random),
                    y: bank.baseline - bank.depth[bin] * CGFloat.random(in: 0...1, using: &random)
                ),
                velocity: CGVector(
                    dx: CGFloat.random(in: -14...14, using: &random), dy: CGFloat.random(in: 0...25, using: &random)
                ),
                radius: CGFloat.random(in: Self.minRadius...1.9, using: &random),
                phase: CGFloat.random(in: 0...(2 * .pi), using: &random),
                settles: true,
                snow: bank.area / CGFloat(count)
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
