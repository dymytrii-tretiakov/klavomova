import AppKit
import Darwin
import Foundation
import KeySwitchCore

@MainActor
public final class MacResourceSampler {
    package struct Reading {
        package let cpu: CPUTicks?
        package let memory: ResourceCapacity?
        package let storage: ResourceCapacity?

        package init(cpu: CPUTicks?, memory: ResourceCapacity?, storage: ResourceCapacity?) {
            self.cpu = cpu
            self.memory = memory
            self.storage = storage
        }
    }

    private let notifications: NotificationCenter
    private let read: () -> Reading
    private var observers: [NSObjectProtocol] = []
    private var previousCPU: CPUTicks?
    private var sleeping = false

    public convenience init() {
        self.init(notifications: NSWorkspace.shared.notificationCenter, read: Self.readSystem)
    }

    package init(notifications: NotificationCenter, read: @escaping () -> Reading) {
        self.notifications = notifications
        self.read = read
        observe(NSWorkspace.willSleepNotification, sleeping: true)
        observe(NSWorkspace.didWakeNotification, sleeping: false)
    }

    isolated deinit {
        for observer in observers {
            notifications.removeObserver(observer)
        }
    }

    public func sample() -> SystemResourceSnapshot {
        guard !sleeping else { return SystemResourceSnapshot(cpu: nil, memory: nil, storage: nil) }
        let reading = read()
        let usage = previousCPU.flatMap { previous in reading.cpu?.usage(since: previous) }
        previousCPU = reading.cpu
        return SystemResourceSnapshot(cpu: usage, memory: reading.memory, storage: reading.storage)
    }

    func resetCPUBaseline() {
        previousCPU = nil
    }

    private func observe(_ name: Notification.Name, sleeping: Bool) {
        let observer = notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sleeping = sleeping
                self?.previousCPU = nil
            }
        }
        observers.append(observer)
    }

    private static func readSystem() -> Reading {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        return Reading(cpu: readCPU(host: host), memory: readMemory(host: host), storage: readStartupStorage())
    }

    private static func readCPU(host: host_t) -> CPUTicks? {
        var info = host_cpu_load_info_data_t()
        let capacity = MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == capacity else { return nil }

        // host_cpu_load_info uses CPU_STATE_USER, SYSTEM, IDLE, NICE in that order.
        let (user, system, idle, nice) = info.cpu_ticks
        return CPUTicks(user: user, system: system, idle: idle, nice: nice)
    }

    private static func readMemory(host: host_t) -> ResourceCapacity? {
        var info = vm_statistics64_data_t()
        let capacity = MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, count == capacity,
              host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        return memoryCapacity(
            anonymous: info.internal_page_count, purgeable: info.purgeable_count, wired: info.wire_count,
            compressed: info.compressor_page_count, pageSize: UInt64(pageSize),
            physicalBytes: ProcessInfo.processInfo.physicalMemory
        )
    }

    package static func memoryCapacity(
        anonymous: UInt32, purgeable: UInt32, wired: UInt32, compressed: UInt32,
        pageSize: UInt64, physicalBytes: UInt64
    ) -> ResourceCapacity? {
        guard pageSize > 0 else { return nil }
        // Count physical compressor pages, and exclude reclaimable pages from anonymous memory.
        let applicationPages = UInt64(anonymous - min(anonymous, purgeable))
        let usedPages = applicationPages + UInt64(wired) + UInt64(compressed)
        let bytes = usedPages.multipliedReportingOverflow(by: pageSize)
        guard !bytes.overflow else { return nil }
        return ResourceCapacity(usedBytes: bytes.partialValue, totalBytes: physicalBytes)
    }

    private static func readStartupStorage() -> ResourceCapacity? {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        guard let volume = try? root.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let total = volume.volumeTotalCapacity, let free = volume.volumeAvailableCapacity,
              total > 0, free >= 0, free <= total else { return nil }
        return ResourceCapacity(usedBytes: UInt64(total - free), totalBytes: UInt64(total))
    }
}
