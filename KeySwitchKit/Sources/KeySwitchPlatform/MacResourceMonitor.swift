import AppKit
import Darwin
import Dispatch
import Foundation
import KeySwitchCore
import Observation

@Observable @MainActor
public final class MacResourceMonitor {
    public private(set) var enabled: Set<ResourceIndicator>
    public private(set) var latest: SystemResourceSnapshot?
    public private(set) var history = ResourceHistory()
    public private(set) var pressure: ResourceMemoryPressure?
    public private(set) var diskRates: ResourceDiskRates?
    public private(set) var timestamp = ContinuousClock.now

    private let defaults: UserDefaults
    private let sampler = MacResourceSampler()
    private let onUpdate: @MainActor () -> Void
    private let notifications = NSWorkspace.shared.notificationCenter
    private var observers: [NSObjectProtocol] = []
    private var sampling: Task<Void, Never>?
    private var disk = MacStartupDiskIO()
    private var running = false
    private var sleeping = false

    public init(defaults: UserDefaults = .standard, onUpdate: @escaping @MainActor () -> Void = {}) {
        self.defaults = defaults
        self.onUpdate = onUpdate
        self.enabled = Set(ResourceIndicator.allCases.filter {
            defaults.object(forKey: Self.key(for: $0)) as? Bool ?? true
        })
    }

    isolated deinit {
        sampling?.cancel()
        for observer in observers { notifications.removeObserver(observer) }
    }

    public func start() {
        guard !running else { return }
        running = true
        observe(NSWorkspace.willSleepNotification, sleeping: true)
        observe(NSWorkspace.didWakeNotification, sleeping: false)
        schedule()
    }

    public func stop() {
        running = false
        sleeping = false
        for observer in observers { notifications.removeObserver(observer) }
        observers.removeAll()
        suspendSampling()
    }

    public func setEnabled(_ value: Bool, for indicator: ResourceIndicator) {
        guard enabled.contains(indicator) != value else { return }
        if value { enabled.insert(indicator) } else { enabled.remove(indicator) }
        defaults.set(value, forKey: Self.key(for: indicator))

        switch indicator {
        case .cpu:
            sampler.resetCPUBaseline()
        case .ram:
            pressure = nil
        case .ssd:
            disk.reset()
            diskRates = nil
        }
        if enabled.isEmpty {
            suspendSampling()
        } else if !running || sleeping {
            onUpdate()
        } else if sampling == nil {
            schedule()
        } else {
            collect()
        }
    }

    private func schedule() {
        guard running, !sleeping, !enabled.isEmpty, sampling == nil else { return }
        collect()
        sampling = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.collect()
            }
        }
    }

    private func collect() {
        let now = ContinuousClock.now
        let sample = sampler.sample()
        history.add(
            at: now, cpu: enabled.contains(.cpu) ? sample.cpu?.total : nil,
            ram: enabled.contains(.ram) ? sample.memory?.usedFraction : nil
        )
        latest = sample
        timestamp = now
        pressure = enabled.contains(.ram) ? Self.readPressure() : nil
        diskRates = enabled.contains(.ssd) ? disk.sample(at: now) : nil
        onUpdate()
    }

    private func suspendSampling() {
        sampling?.cancel()
        sampling = nil
        latest = nil
        pressure = nil
        diskRates = nil
        disk.reset()
        sampler.resetCPUBaseline()
        timestamp = .now
        history.add(at: timestamp, cpu: nil, ram: nil)
        onUpdate()
    }

    private func observe(_ name: Notification.Name, sleeping: Bool) {
        let observer = notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sleeping = sleeping
                if sleeping { self.suspendSampling() }
                else {
                    // Let the underlying sampler process the same wake notification first.
                    Task { @MainActor [weak self] in self?.schedule() }
                }
            }
        }
        observers.append(observer)
    }

    private static func key(for indicator: ResourceIndicator) -> String {
        "resourceIndicator.\(indicator.rawValue)"
    }

    private static func readPressure() -> ResourceMemoryPressure? {
        // XNU exposes the Dispatch event flags here, separate from its internal pressure levels.
        var level: UInt32 = 0
        var size = MemoryLayout.size(ofValue: level)
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0,
              size == MemoryLayout<UInt32>.size else { return nil }
        switch UInt(level) {
        case DispatchSource.MemoryPressureEvent.normal.rawValue: return .normal
        case DispatchSource.MemoryPressureEvent.warning.rawValue: return .warning
        case DispatchSource.MemoryPressureEvent.critical.rawValue: return .critical
        default: return nil
        }
    }
}
