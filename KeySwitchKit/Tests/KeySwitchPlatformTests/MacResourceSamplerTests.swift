import AppKit
import KeySwitchCore
import KeySwitchPlatform
import Testing

@MainActor
@Test
func cpuNeedsTwoReadingsAndIncludesNiceTimeInUserLoad() throws {
    let capacity = try #require(ResourceCapacity(usedBytes: 25, totalBytes: 100))
    var ticks = CPUTicks(user: 100, system: 200, idle: 300, nice: 50)
    let sampler = MacResourceSampler(notifications: NotificationCenter()) {
        .init(cpu: ticks, memory: capacity, storage: capacity)
    }

    let first = sampler.sample()
    #expect(first.cpu == nil)
    #expect(first.memory == capacity)
    #expect(first.storage == capacity)

    ticks = CPUTicks(user: 130, system: 220, idle: 340, nice: 60)
    let second = try #require(sampler.sample().cpu)
    #expect(second.user == 0.4)
    #expect(second.system == 0.2)
    #expect(second.idle == 0.4)
    #expect(abs(second.total - 0.6) < 0.000_001)
}

@MainActor
@Test
func cpuSkipsAResetOrMissingReadingAndContinuesOtherMetrics() throws {
    let capacity = try #require(ResourceCapacity(usedBytes: 75, totalBytes: 100))
    var cpu: CPUTicks? = CPUTicks(user: 100, system: 200, idle: 300, nice: 50)
    let sampler = MacResourceSampler(notifications: NotificationCenter()) {
        .init(cpu: cpu, memory: nil, storage: capacity)
    }
    #expect(sampler.sample().cpu == nil)

    cpu = CPUTicks(user: 10, system: 20, idle: 30, nice: 5)
    let afterReset = sampler.sample()
    #expect(afterReset.cpu == nil)
    #expect(afterReset.memory == nil)
    #expect(afterReset.storage == capacity)
    #expect(sampler.sample().cpu == nil)

    cpu = nil
    #expect(sampler.sample().cpu == nil)
    cpu = CPUTicks(user: 20, system: 25, idle: 40, nice: 5)
    #expect(sampler.sample().cpu == nil)
    cpu = CPUTicks(user: 30, system: 30, idle: 50, nice: 5)
    #expect(sampler.sample().cpu != nil)
}

@MainActor
@Test
func sleepClearsTheBaselineAndWakeDoesNotIncludeTheSleepInterval() throws {
    let center = NotificationCenter()
    let capacity = try #require(ResourceCapacity(usedBytes: 1, totalBytes: 2))
    var readCount = 0
    let sampler = MacResourceSampler(notifications: center) {
        readCount += 1
        return .init(
            cpu: CPUTicks(user: UInt32(readCount), system: 0, idle: UInt32(readCount), nice: 0),
            memory: capacity, storage: nil
        )
    }
    #expect(sampler.sample().cpu == nil)
    #expect(sampler.sample().cpu?.total == 0.5)

    center.post(name: NSWorkspace.willSleepNotification, object: nil)
    let asleep = sampler.sample()
    #expect(asleep.cpu == nil)
    #expect(asleep.memory == nil)
    #expect(readCount == 2)

    center.post(name: NSWorkspace.didWakeNotification, object: nil)
    let firstAwake = sampler.sample()
    #expect(firstAwake.cpu == nil)
    #expect(firstAwake.memory == capacity)
    #expect(firstAwake.storage == nil)
    #expect(sampler.sample().cpu?.total == 0.5)
}

@Test
func cpuCountersCanWrapWithoutProducingASpike() throws {
    let previous = CPUTicks(user: .max - 5, system: 10, idle: 20, nice: 5)
    let current = CPUTicks(user: 4, system: 10, idle: 30, nice: 5)
    let result = try #require(current.usage(since: previous))
    #expect(result.total == 0.5)
    #expect(result.idle == 0.5)
}

@MainActor
@Test
func memoryCountsPhysicalCompressedPagesAndExcludesReclaimableAnonymousPages() throws {
    let capacity = try #require(MacResourceSampler.memoryCapacity(
        anonymous: 30, purgeable: 10, wired: 20, compressed: 10, pageSize: 16_384, physicalBytes: 1_638_400
    ))
    #expect(capacity.usedBytes == 819_200)
    #expect(capacity.availableBytes == 819_200)
    #expect(capacity.usedFraction == 0.5)

    let invalid = MacResourceSampler.memoryCapacity(
        anonymous: 0, purgeable: 1, wired: .max, compressed: .max, pageSize: .max, physicalBytes: 1024
    )
    #expect(invalid == nil)
    #expect(ResourceCapacity(usedBytes: 101, totalBytes: 100) == nil)
    #expect(ResourceCapacity(usedBytes: 0, totalBytes: 0) == nil)
}
