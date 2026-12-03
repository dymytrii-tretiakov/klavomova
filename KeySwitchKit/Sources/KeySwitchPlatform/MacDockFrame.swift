import AppKit
import ApplicationServices

/// Where the Dock's platter is. The Dock's own window covers the whole screen, so the window list says nothing
/// about it; its accessibility tree does.
public enum MacDockFrame {
    /// How far the platter extends beyond the frame of the Dock's accessibility list. Assumed to be nothing: the
    /// list is taken for the platter. Erring this way puts the snow slightly inside the platter, where the Dock
    /// hides it; erring the other way would leave it lying on air.
    static let padding = CGSize.zero
    /// A Dock too busy to answer in this time is treated as unknown rather than stalling the main thread.
    static let timeout: Float = 0.1

    /// The platter's frame in global AppKit screen coordinates; nil when it cannot be read: no Accessibility
    /// permission (never asked for here), no Dock, or an accessibility error.
    @MainActor
    public static func current() -> CGRect? {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return nil }
        let application = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(application, timeout)
        // The timeout is per element, so every element asked gets it.
        guard let children = value(of: application, kAXChildrenAttribute) as? [AXUIElement],
              let list = children.first(where: { child in
                  AXUIElementSetMessagingTimeout(child, timeout)
                  return (value(of: child, kAXRoleAttribute) as? String) == kAXListRole
              })
        else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = value(of: list, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let extent = value(of: list, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(extent, to: AXValue.self), .cgSize, &size)
        else { return nil }
        // Accessibility measures from the top-left corner of the primary display, the one whose AppKit origin is
        // zero.
        let primaryHeight = NSScreen.screens.first { $0.frame.origin == .zero }?.frame.height
            ?? NSScreen.screens.first?.frame.height ?? 0
        return platter(list: CGRect(origin: origin, size: size), primaryHeight: primaryHeight)
    }

    /// The platter in AppKit coordinates for a list frame in accessibility (top-left origin) coordinates; nil for
    /// a frame that cannot be a Dock.
    static func platter(list: CGRect, primaryHeight: CGFloat) -> CGRect? {
        guard list.width >= 24, list.height >= 24, primaryHeight > 0 else { return nil }
        let grown = list.insetBy(dx: -padding.width, dy: -padding.height)
        return CGRect(x: grown.minX, y: primaryHeight - grown.maxY, width: grown.width, height: grown.height)
    }

    private static func value(of element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }
}
