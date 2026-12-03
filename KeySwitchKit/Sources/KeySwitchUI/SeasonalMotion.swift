import CoreGraphics
import Foundation

struct GarlandMotion {
    struct Lamp {
        let anchor: CGPoint
        var angle = 0.0
        var velocity = 0.0
    }

    private(set) var lamps: [Lamp] = []
    private(set) var pointer: CGPoint?

    static func cableY(at x: CGFloat, width: CGFloat) -> CGFloat {
        2 + 3 * pow(sin((x - 6) / max(1, width - 12) * .pi * 3), 2)
    }

    mutating func resize(width: CGFloat) {
        pointer = nil
        guard width >= 30 else {
            lamps = []
            return
        }
        let count = max(2, Int((width - 20) / 32) + 1)
        lamps = (0..<count).map { index in
            let x = 12 + CGFloat(index) * (width - 24) / CGFloat(count - 1)
            return Lamp(anchor: CGPoint(x: x, y: Self.cableY(at: x, width: width)))
        }
    }

    mutating func point(at point: CGPoint?, reduceMotion: Bool) {
        let previous = pointer
        pointer = point
        guard !reduceMotion, let point else { return }
        let travel = previous.map { point.x - $0.x + (point.y - $0.y) * 0.4 } ?? 4
        let impulse = max(-10, min(10, travel)) * 0.17
        for index in lamps.indices {
            let anchor = lamps[index].anchor
            let distance = hypot(point.x - anchor.x, point.y - anchor.y - 6)
            lamps[index].velocity += impulse * exp(-pow(distance / 24, 2))
        }
    }

    mutating func step(seconds: Double) {
        let angles = lamps.map(\.angle)
        for index in lamps.indices {
            let angle = angles[index]
            let left = index > 0 ? angles[index - 1] : 0
            let right = index + 1 < angles.count ? angles[index + 1] : 0
            let neighborForce = 76 * (left + right - 2 * angle)
            lamps[index].velocity += (neighborForce - 61 * angle - 7.5 * lamps[index].velocity) * seconds
            lamps[index].angle = max(-0.72, min(0.72, angle + lamps[index].velocity * seconds))
        }
    }

    func emphasis(for lamp: Lamp) -> Double {
        guard let pointer else { return 0 }
        let distance = hypot(pointer.x - lamp.anchor.x, pointer.y - lamp.anchor.y - 6)
        return pow(max(0, 1 - distance / 25), 2)
    }
}

struct SnowMotion {
    struct Flake {
        var position: CGPoint
        var speed: CGFloat
        let radius: CGFloat
        let drift: CGFloat
        let landingBin: Int?
    }

    static let edge: CGFloat = 13
    static let gutter: CGFloat = 6
    static let binWidth: CGFloat = 8

    private(set) var flakes: [Flake] = []
    private(set) var depth: [CGFloat] = []
    private var spawnCredit = 0.0
    private var nextLandsOnTop = true

    mutating func resize(width: CGFloat) {
        let capacity = max(0, Int((width - 2 * Self.gutter) / Self.binWidth))
        depth = Array(repeating: 0, count: capacity)
        flakes.removeAll()
        spawnCredit = 0
        nextLandsOnTop = true
    }

    mutating func step(seconds: Double, size: CGSize, random: inout some RandomNumberGenerator) {
        guard !depth.isEmpty, size.height > Self.edge else { return }
        spawnCredit += seconds * min(24, Double(size.width) / 18)
        while spawnCredit >= 1 {
            spawnCredit -= 1
            if flakes.count < 85 { spawn(width: size.width, random: &random) }
        }
        flakes = flakes.filter { flake in
            if let bin = flake.landingBin, flake.position.y >= Self.edge - 1 - depth[bin] {
                depth[bin] = min(4, depth[bin] + flake.radius * 0.7)
                return false
            }
            return flake.position.y < size.height + flake.radius
        }
        for index in flakes.indices {
            flakes[index].speed = min(86, flakes[index].speed + 62 * seconds)
            flakes[index].position.y += flakes[index].speed * seconds
        }
    }

    private mutating func spawn(width: CGFloat, random: inout some RandomNumberGenerator) {
        let landingBin = nextLandsOnTop ? Int.random(in: depth.indices, using: &random) : nil
        nextLandsOnTop.toggle()
        let x: CGFloat
        if let landingBin {
            x = Self.gutter + (CGFloat(landingBin) + CGFloat.random(in: 0.2...0.8, using: &random)) * Self.binWidth
        } else {
            x = Bool.random(using: &random) ? Self.gutter / 2 : width - Self.gutter / 2
        }
        flakes.append(Flake(
            position: CGPoint(x: x, y: CGFloat.random(in: -7 ... -1, using: &random)),
            speed: CGFloat.random(in: 12...25, using: &random),
            radius: CGFloat.random(in: 0.7...1.35, using: &random),
            drift: CGFloat.random(in: 0...(2 * .pi), using: &random),
            landingBin: landingBin
        ))
    }
}
