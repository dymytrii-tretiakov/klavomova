public enum ResourceIndicator: String, CaseIterable, Identifiable, Sendable {
    case cpu, ram, ssd

    public var id: Self { self }
    public var name: String { rawValue.uppercased() }

    public func fraction(in sample: SystemResourceSnapshot?) -> Double? {
        switch self {
        case .cpu: sample?.cpu?.total
        case .ram: sample?.memory?.usedFraction
        case .ssd: sample?.storage?.usedFraction
        }
    }
}

public enum ResourceMemoryPressure: Equatable, Sendable {
    case normal, warning, critical
}

public struct ResourceDiskRates: Equatable, Sendable {
    public let readBytesPerSecond: Double
    public let writtenBytesPerSecond: Double

    package init(readBytesPerSecond: Double, writtenBytesPerSecond: Double) {
        self.readBytesPerSecond = readBytesPerSecond
        self.writtenBytesPerSecond = writtenBytesPerSecond
    }
}

public struct ResourceHistory: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        public let time: Double
        public let fraction: Double
    }

    private struct Sample: Equatable, Sendable {
        let time: ContinuousClock.Instant
        let cpu: Double?
        let ram: Double?
    }

    private static let windowSeconds: Int64 = 300
    private static let gap: Duration = .seconds(5)
    private var samples: [Sample] = []

    public init() {}

    package mutating func add(at time: ContinuousClock.Instant, cpu: Double?, ram: Double?) {
        prune(at: time)
        samples.append(Sample(time: time, cpu: cpu, ram: ram))
    }

    package mutating func prune(at time: ContinuousClock.Instant) {
        let cutoff = time.advanced(by: .seconds(-Self.windowSeconds))
        if let first = samples.firstIndex(where: { $0.time >= cutoff }) {
            samples.removeFirst(first)
        } else {
            samples.removeAll()
        }
    }

    public func segments(for indicator: ResourceIndicator, endingAt end: ContinuousClock.Instant) -> [[Point]] {
        let cutoff = end.advanced(by: .seconds(-Self.windowSeconds))
        var segments: [[Point]] = []
        var last: ContinuousClock.Instant?
        for sample in samples where sample.time >= cutoff && sample.time <= end {
            let fraction: Double? = switch indicator {
            case .cpu: sample.cpu
            case .ram: sample.ram
            case .ssd: nil
            }
            guard let fraction else {
                last = nil
                continue
            }
            let offset = cutoff.duration(to: sample.time).components
            let seconds = Double(offset.seconds) + Double(offset.attoseconds) / 1e18
            let point = Point(time: seconds / Double(Self.windowSeconds), fraction: fraction)
            if let last, last.duration(to: sample.time) <= Self.gap, !segments.isEmpty {
                segments[segments.count - 1].append(point)
            } else {
                segments.append([point])
            }
            last = sample.time
        }
        return segments
    }
}
