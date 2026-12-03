public struct CPUUsage: Equatable, Sendable {
    public let user: Double
    public let system: Double
    public let idle: Double

    public var total: Double { user + system }

    fileprivate init(user: UInt64, system: UInt64, idle: UInt64) {
        let ticks = Double(user + system + idle)
        self.user = Double(user) / ticks
        self.system = Double(system) / ticks
        self.idle = Double(idle) / ticks
    }
}

public struct ResourceCapacity: Equatable, Sendable {
    public let usedBytes: UInt64
    public let totalBytes: UInt64

    public var availableBytes: UInt64 { totalBytes - usedBytes }
    public var usedFraction: Double { Double(usedBytes) / Double(totalBytes) }

    package init?(usedBytes: UInt64, totalBytes: UInt64) {
        guard totalBytes > 0, usedBytes <= totalBytes else { return nil }
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
    }
}

public struct SystemResourceSnapshot: Equatable, Sendable {
    public let cpu: CPUUsage?
    public let memory: ResourceCapacity?
    public let storage: ResourceCapacity?

    package init(cpu: CPUUsage?, memory: ResourceCapacity?, storage: ResourceCapacity?) {
        self.cpu = cpu
        self.memory = memory
        self.storage = storage
    }
}

package struct CPUTicks {
    package let user: UInt32
    package let system: UInt32
    package let idle: UInt32
    package let nice: UInt32

    package init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    package func usage(since previous: Self) -> CPUUsage? {
        let user = self.user &- previous.user
        let system = self.system &- previous.system
        let idle = self.idle &- previous.idle
        let nice = self.nice &- previous.nice

        // Small modular deltas can cross a UInt32 rollover. A larger backward jump is a reset.
        let largestDelta = max(max(user, system), max(idle, nice))
        guard largestDelta > 0, largestDelta <= UInt32.max / 2 else { return nil }
        return CPUUsage(user: UInt64(user) + UInt64(nice), system: UInt64(system), idle: UInt64(idle))
    }
}
