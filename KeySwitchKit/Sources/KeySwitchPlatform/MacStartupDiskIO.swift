import Darwin
import Foundation
import IOKit
import KeySwitchCore

struct DiskIOCounters {
    let driver: UInt64
    let readBytes: UInt64
    let writtenBytes: UInt64

    func rates(since previous: Self, elapsed: Duration) -> ResourceDiskRates? {
        let parts = elapsed.components
        let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        guard driver == previous.driver, seconds > 0, seconds <= 5,
              readBytes >= previous.readBytes, writtenBytes >= previous.writtenBytes else { return nil }
        return ResourceDiskRates(
            readBytesPerSecond: Double(readBytes - previous.readBytes) / seconds,
            writtenBytesPerSecond: Double(writtenBytes - previous.writtenBytes) / seconds
        )
    }
}

struct MacStartupDiskIO {
    private var previous: (counters: DiskIOCounters, time: ContinuousClock.Instant)?
    private var resolvedDriver: UInt64?
    private var retryAfter: ContinuousClock.Instant?

    mutating func reset() {
        previous = nil
        resolvedDriver = nil
        retryAfter = nil
    }

    mutating func sample(at now: ContinuousClock.Instant) -> ResourceDiskRates? {
        if resolvedDriver == nil {
            guard retryAfter.map({ now >= $0 }) ?? true else { return nil }
            resolvedDriver = Self.findDriver()
            retryAfter = now.advanced(by: .seconds(15))
        }
        guard let resolvedDriver, let current = Self.read(driver: resolvedDriver) else {
            previous = nil
            resolvedDriver = nil
            return nil
        }
        let rates = previous.flatMap { current.rates(since: $0.counters, elapsed: $0.time.duration(to: now)) }
        previous = (current, now)
        return rates
    }

    private static func findDriver() -> UInt64? {
        var mount = statfs()
        guard statfs("/", &mount) == 0 else { return nil }
        let name = withUnsafeBytes(of: &mount.f_mntfromname) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        guard name.hasPrefix("/dev/disk") else { return nil }
        let bsdName = String(name.dropFirst("/dev/".count))
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName),
              let media = soleService(matching) else { return nil }

        var entry = media
        defer { IOObjectRelease(entry) }
        for _ in 0..<24 {
            if IOObjectConformsTo(entry, "IOBlockStorageDriver") != 0 {
                guard let characteristics = IORegistryEntrySearchCFProperty(
                    entry, kIOServicePlane, "Device Characteristics" as CFString, kCFAllocatorDefault,
                    IOOptionBits(kIORegistryIterateParents | kIORegistryIterateRecursively)
                ) as? [String: Any],
                      characteristics["Medium Type"] as? String == "Solid State" else { return nil }
                var id: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS else { return nil }
                return id
            }

            var parents: io_iterator_t = 0
            guard IORegistryEntryGetParentIterator(entry, kIOServicePlane, &parents) == KERN_SUCCESS else { return nil }
            guard let next = soleEntry(in: parents) else { return nil }
            IOObjectRelease(entry)
            entry = next
        }
        return nil
    }

    private static func soleService(_ matching: CFDictionary) -> io_service_t? {
        var matches: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &matches) == KERN_SUCCESS else { return nil }
        return soleEntry(in: matches)
    }

    private static func soleEntry(in iterator: io_iterator_t) -> io_registry_entry_t? {
        defer { IOObjectRelease(iterator) }
        let first = IOIteratorNext(iterator)
        guard first != 0 else { return nil }
        let second = IOIteratorNext(iterator)
        guard second == 0 else {
            IOObjectRelease(first)
            IOObjectRelease(second)
            return nil
        }
        return first
    }

    private static func read(driver: UInt64) -> DiskIOCounters? {
        guard let matching = IORegistryEntryIDMatching(driver), let entry = soleService(matching) else { return nil }
        defer { IOObjectRelease(entry) }
        guard let stats = IORegistryEntryCreateCFProperty(
            entry, "Statistics" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() as? [String: UInt64],
              let readBytes = stats["Bytes (Read)"], let writtenBytes = stats["Bytes (Write)"] else { return nil }
        return DiskIOCounters(driver: driver, readBytes: readBytes, writtenBytes: writtenBytes)
    }
}
