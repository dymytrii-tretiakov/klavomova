import AppKit
import ApplicationServices

/// Where the Dock's platter is. The Dock's own window covers the whole screen, so the window list says nothing
/// about it; its accessibility tree does.
public enum MacDockFrame {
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
        guard let listFrame = frame(of: list) else { return nil }
        // The first and the last item are enough: at most one end of the Dock is magnified at a time.
        var items: [CGRect] = []
        if let children = value(of: list, kAXChildrenAttribute) as? [AXUIElement], let first = children.first {
            for item in children.count > 1 ? [first, children[children.count - 1]] : [first] {
                AXUIElementSetMessagingTimeout(item, timeout)
                // A Dock that stopped answering is not asked again in this reading.
                guard let itemFrame = frame(of: item) else { break }
                items.append(itemFrame)
            }
        }
        // Accessibility measures from the top-left corner of the primary display, the one whose AppKit origin is
        // zero.
        let primaryHeight = NSScreen.screens.first { $0.frame.origin == .zero }?.frame.height
            ?? NSScreen.screens.first?.frame.height ?? 0
        return platter(list: listFrame, items: items, primaryHeight: primaryHeight)
    }

    /// The platter in AppKit coordinates for frames in accessibility (top-left origin) coordinates; nil for a list
    /// that cannot be a Dock.
    ///
    /// The list is as long as the platter but does not lie on it: measured on macOS 27 with the Dock at the
    /// bottom, it sits 5 pt higher, and snow resting on it hangs above the glass. The items do lie on the platter
    /// across its short side, so the list gives the long side and an item the short one. A magnified item is
    /// larger than the platter, hence the smallest of those given. Without items the list is all there is.
    static func platter(list: CGRect, items: [CGRect], primaryHeight: CGFloat) -> CGRect? {
        guard list.width >= 24, list.height >= 24, primaryHeight > 0 else { return nil }
        var platter = list
        if list.width >= list.height {
            if let item = items.filter({ $0.height >= 24 }).min(by: { $0.height < $1.height }) {
                platter = CGRect(x: list.minX, y: item.minY, width: list.width, height: item.height)
            }
        } else if let item = items.filter({ $0.width >= 24 }).min(by: { $0.width < $1.width }) {
            platter = CGRect(x: item.minX, y: list.minY, width: item.width, height: list.height)
        }
        return CGRect(x: platter.minX, y: primaryHeight - platter.maxY, width: platter.width, height: platter.height)
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = value(of: element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let extent = value(of: element, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(extent, to: AXValue.self), .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func value(of element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }
}
