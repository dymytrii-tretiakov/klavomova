public struct InputAccess: Equatable, Sendable {
    public let canMonitorInput: Bool
    public let canUseAccessibility: Bool

    public init(canMonitorInput: Bool, canUseAccessibility: Bool) {
        self.canMonitorInput = canMonitorInput
        self.canUseAccessibility = canUseAccessibility
    }

    public var isReady: Bool {
        canMonitorInput && canUseAccessibility
    }
}

public enum InputPermission: Sendable {
    case inputMonitoring
    case accessibility
}

@MainActor
public protocol InputAccessProviding {
    func currentAccess() -> InputAccess
    func request(_ permission: InputPermission)
}
