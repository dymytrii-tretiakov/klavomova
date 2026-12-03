@preconcurrency import ApplicationServices
import AppKit
import CoreGraphics
import KeySwitchCore

public struct MacInputAccess: InputAccessProviding {
    public init() {}

    public func currentAccess() -> InputAccess {
        InputAccess(
            canMonitorInput: CGPreflightListenEventAccess(),
            canUseAccessibility: AXIsProcessTrusted()
        )
    }

    /// Asks macOS for the permission and opens its System Settings pane.
    ///
    /// macOS shows its own prompt, which also adds the app to the pane's list, only once per app identity, and every
    /// later request returns silently. The app cannot tell which case it is in, so the pane always opens while the
    /// permission is missing: on a first request it sits behind the system prompt, later it is the only way forward.
    public func request(_ permission: InputPermission) {
        let granted: Bool
        switch permission {
        case .inputMonitoring:
            granted = CGRequestListenEventAccess()
        case .accessibility:
            let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            granted = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        }
        guard !granted else { return }
        let pane = switch permission {
        case .inputMonitoring: "Privacy_ListenEvent"
        case .accessibility: "Privacy_Accessibility"
        }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}
