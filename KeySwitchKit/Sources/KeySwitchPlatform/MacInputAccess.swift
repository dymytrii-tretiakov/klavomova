@preconcurrency import ApplicationServices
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

    public func request(_ permission: InputPermission) {
        switch permission {
        case .inputMonitoring:
            _ = CGRequestListenEventAccess()
        case .accessibility:
            let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        }
    }
}
