import AppKit
import CoreGraphics

/// Where the other applications' windows are on screen. Window bounds are public information: this reads no
/// window names or contents, so it needs no Screen Recording permission.
public enum MacWindowFrames {
    public struct Entry: Equatable, Sendable {
        /// The window server's number for the window (`NSWindow.windowNumber`).
        public let number: Int
        /// Frame in global AppKit screen coordinates (origin at the primary display's bottom-left corner).
        public let frame: CGRect

        public init(number: Int, frame: CGRect) {
            self.number = number
            self.frame = frame
        }
    }

    /// Smaller windows are tooltips, status items and the like, not something snow should lie on.
    static let minimumSize = CGSize(width: 80, height: 40)

    /// Ordinary on-screen windows of every application, front to back.
    @MainActor
    public static func visible() -> [Entry] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return [] }
        // Core Graphics measures from the top-left corner of the primary display, the one whose AppKit origin is zero.
        let primaryHeight = NSScreen.screens.first { $0.frame.origin == .zero }?.frame.height
            ?? NSScreen.screens.first?.frame.height ?? 0
        return entries(from: list, primaryHeight: primaryHeight)
    }

    static func entries(from list: [[String: Any]], primaryHeight: CGFloat) -> [Entry] {
        list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0,
                  let number = info[kCGWindowNumber as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= minimumSize.width, rect.height >= minimumSize.height else { return nil }
            return Entry(
                number: number,
                frame: CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
            )
        }
    }
}
