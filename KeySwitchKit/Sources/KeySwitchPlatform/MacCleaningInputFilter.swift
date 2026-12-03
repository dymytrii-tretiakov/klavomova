import AppKit
import Carbon
import CoreGraphics
import KeySwitchCore

public enum MacCleaningInputError: Error, Equatable {
    case alreadyRunning
    case invalidDuration
    case inputAccessUnavailable
    case controlsHeld
    case filterUnavailable
}

public enum MacCleaningInputEnd: Equatable, Sendable {
    case expired
    case unlocked
    case cancelled
    case sleep
    case sessionChanged
    case inputAccessLost
    case filterDisabled
}

@MainActor
public final class MacCleaningInputFilter {
    public var isActive: Bool { session.deadline != nil }
    public var deadline: ContinuousClock.Instant? { session.deadline }

    private static let filteredTypes: [CGEventType] = [
        .keyDown, .keyUp, .flagsChanged,
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
        .scrollWheel
    ]
    private static let eventMask = filteredTypes.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }

    @MainActor
    private final class CallbackContext {
        weak var filter: MacCleaningInputFilter?

        init(filter: MacCleaningInputFilter) {
            self.filter = filter
        }
    }

    private lazy var callbackContext = CallbackContext(filter: self)
    private let onProgress: @MainActor (CleaningUnlockProgress) -> Void
    private let onEnd: @MainActor (MacCleaningInputEnd) -> Void
    private var session = CleaningInputSession()
    private var unlock = CleaningUnlockProgress()
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var healthTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var pendingEnd: MacCleaningInputEnd?

    public init(
        onProgress: @escaping @MainActor (CleaningUnlockProgress) -> Void = { _ in },
        onEnd: @escaping @MainActor (MacCleaningInputEnd) -> Void = { _ in }
    ) {
        self.onProgress = onProgress
        self.onEnd = onEnd
    }

    isolated deinit {
        tearDown()
    }

    public func start(for duration: Duration) throws(MacCleaningInputError) {
        guard !isActive else { throw .alreadyRunning }
        guard CleaningInputSession.supports(duration) else { throw .invalidDuration }
        guard Self.canFilterInput else { throw .inputAccessUnavailable }

        // Starting with a held control would suppress a release for input already delivered to the host.
        guard !Self.controlsAreHeld() else { throw .controlsHeld }
        guard let installed = Self.installedFilters() else { throw .filterUnavailable }
        let before = Set(installed.map(\.eventTapID))
        guard let port = CGEvent.tapCreate(
                  tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                  eventsOfInterest: Self.eventMask, callback: { _, type, event, context in
                      guard let context else { return Unmanaged.passUnretained(event) }
                      let owner = Unmanaged<CallbackContext>.fromOpaque(context).takeUnretainedValue()
                      let key = MacCleaningInputFilter.unlockKey(type: type, event: event)
                      let shouldPass = MainActor.assumeIsolated {
                          owner.filter?.shouldPass(type, key: key) ?? true
                      }
                      return shouldPass ? Unmanaged.passUnretained(event) : nil
                  },
                  userInfo: Unmanaged.passUnretained(callbackContext).toOpaque()
              ) else { throw .filterUnavailable }

        self.port = port
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            tearDown()
            throw .filterUnavailable
        }

        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        guard CGEvent.tapIsEnabled(tap: port),
              Self.installedFilters()?.contains(where: {
                  !before.contains($0.eventTapID) && $0.enabled
                      && $0.eventsOfInterest & Self.eventMask == Self.eventMask
              }) == true else {
            tearDown()
            throw .filterUnavailable
        }

        guard !Self.controlsAreHeld() else {
            tearDown()
            throw .controlsHeld
        }
        guard session.start(for: duration, at: .now), let deadline = session.deadline else {
            tearDown()
            throw .filterUnavailable
        }
        observe(NSWorkspace.willSleepNotification, reason: .sleep)
        observe(NSWorkspace.sessionDidResignActiveNotification, reason: .sessionChanged)
        beginHealthChecks(until: deadline)
    }

    public func stop() {
        finish(pendingEnd ?? .cancelled)
    }

    private func shouldPass(_ type: CGEventType, key: CleaningUnlockKey?) -> Bool {
        guard isActive else { return true }
        if let pendingEnd {
            return pendingEnd != .expired || !Self.isReturn(key)
        }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            endAfterCallback(.filterDisabled)
            return true
        }
        if session.hasExpired(at: .now) {
            endAfterCallback(.expired)
            return !Self.isReturn(key)
        }
        if let key, let deadline {
            let previous = unlock
            if unlock.consume(key) {
                endAfterCallback(.unlocked)
            } else if previous.matched != unlock.matched || previous.feedback != unlock.feedback {
                let current = unlock
                Task { @MainActor [weak self] in
                    guard let self, self.deadline == deadline, self.unlock == current else { return }
                    self.onProgress(current)
                }
            }
        }
        return !Self.filteredTypes.contains(type)
    }

    private static func isReturn(_ key: CleaningUnlockKey?) -> Bool {
        switch key {
        case .returnDown?, .returnUp?: true
        default: false
        }
    }

    nonisolated private static func unlockKey(type: CGEventType, event: CGEvent) -> CleaningUnlockKey? {
        guard type == .keyDown || type == .keyUp else { return nil }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyUp {
            if code == kVK_Return || code == kVK_ANSI_KeypadEnter { return .returnUp(UInt16(code)) }
            return nil
        }
        let commandFlags: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn]
        guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
              event.flags.intersection(commandFlags).isEmpty else { return nil }
        switch Int(code) {
        case kVK_Return, kVK_ANSI_KeypadEnter: return .returnDown(UInt16(code))
        case kVK_Delete: return .delete
        case kVK_ANSI_U: return .letter("u")
        case kVK_ANSI_N: return .letter("n")
        case kVK_ANSI_L: return .letter("l")
        case kVK_ANSI_O: return .letter("o")
        case kVK_ANSI_C: return .letter("c")
        case kVK_ANSI_K: return .letter("k")
        default:
            return (0...kVK_ANSI_Grave).contains(Int(code)) ? .incorrect : nil
        }
    }

    private func endAfterCallback(_ reason: MacCleaningInputEnd) {
        pendingEnd = reason
        Task { @MainActor [weak self] in
            guard let self, let pendingEnd = self.pendingEnd else { return }
            self.finish(pendingEnd)
        }
    }

    private func beginHealthChecks(until deadline: ContinuousClock.Instant) {
        healthTask = Task { @MainActor [weak self] in
            let clock = ContinuousClock()
            while !Task.isCancelled {
                do { try await clock.sleep(until: min(deadline, clock.now.advanced(by: .milliseconds(200)))) }
                catch { return }
                guard !Task.isCancelled, let self else { return }
                if let reason = self.terminationReason(at: clock.now) {
                    self.finish(reason)
                    return
                }
            }
        }
    }

    private func terminationReason(at now: ContinuousClock.Instant) -> MacCleaningInputEnd? {
        if let pendingEnd { return pendingEnd }
        if session.hasExpired(at: now) { return .expired }
        if !Self.canFilterInput { return .inputAccessLost }
        guard let port, CFMachPortIsValid(port), CGEvent.tapIsEnabled(tap: port) else { return .filterDisabled }
        return nil
    }

    private func observe(_ name: Notification.Name, reason: MacCleaningInputEnd) {
        let observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: name, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.finish(self.pendingEnd ?? reason)
            }
        }
        observers.append(observer)
    }

    private func finish(_ reason: MacCleaningInputEnd) {
        guard session.end() else { return }
        tearDown()
        onEnd(reason)
    }

    private func tearDown() {
        healthTask?.cancel()
        healthTask = nil
        pendingEnd = nil
        unlock = CleaningUnlockProgress()
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        source = nil
        port = nil
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
    }

    private static var canFilterInput: Bool {
        MacInputAccess().currentAccess().isReady && !IsSecureEventInputEnabled()
    }

    private static func controlsAreHeld() -> Bool {
        let state = CGEventSourceStateID.combinedSessionState
        let modifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]
        return !CGEventSource.flagsState(state).intersection(modifiers).isEmpty
            || (0..<128).contains { CGEventSource.keyState(state, key: CGKeyCode($0)) }
            || (0..<32).contains {
                guard let button = CGMouseButton(rawValue: UInt32($0)) else { return false }
                return CGEventSource.buttonState(state, button: button)
            }
    }

    private static func installedFilters() -> [CGEventTapInformation]? {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success else { return nil }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count) + 16)
        guard CGGetEventTapList(UInt32(taps.count), &taps, &count) == .success, count <= taps.count else {
            return nil
        }
        return taps.prefix(Int(count)).filter {
            $0.tappingProcess == ProcessInfo.processInfo.processIdentifier
                && $0.tapPoint == .cgSessionEventTap && $0.options == .defaultTap && $0.processBeingTapped == 0
        }
    }
}
