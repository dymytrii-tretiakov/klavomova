@preconcurrency import ApplicationServices
import AppKit
import CoreGraphics
import KeySwitchCore

public struct MacInputAccess: InputAccessProviding {
    private let defaults: UserDefaults
    private static let requestedKeyPrefix = "inputAccessRequested."

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func currentAccess() -> InputAccess {
        InputAccess(
            canMonitorInput: CGPreflightListenEventAccess(),
            canUseAccessibility: AXIsProcessTrusted()
        )
    }

    /// Asks macOS for the permission, and opens its System Settings pane when the system will not ask again.
    ///
    /// macOS shows its own prompt, which also adds the app to the pane's list, only once per app identity. Every later
    /// request returns silently, so without the pane the button would appear to do nothing. The pane is not opened on
    /// the first request, where it would cover the system prompt.
    public func request(_ permission: InputPermission) {
        let key = Self.requestedKeyPrefix + Self.name(of: permission)
        let wasRequested = defaults.bool(forKey: key)
        defaults.set(true, forKey: key)

        let granted: Bool
        switch permission {
        case .inputMonitoring:
            granted = CGRequestListenEventAccess()
        case .accessibility:
            let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            granted = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        }
        guard wasRequested, !granted else { return }
        openSettings(for: permission)
    }

    private func openSettings(for permission: InputPermission) {
        let pane = switch permission {
        case .inputMonitoring: "Privacy_ListenEvent"
        case .accessibility: "Privacy_Accessibility"
        }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    private static func name(of permission: InputPermission) -> String {
        switch permission {
        case .inputMonitoring: "inputMonitoring"
        case .accessibility: "accessibility"
        }
    }
}
