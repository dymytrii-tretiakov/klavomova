import AppKit
import SwiftUI

/// Shared look of Klavomova surfaces: one glass layer per surface, plain content on top of it.
public enum KlavomovaStyle {
    /// Violet of the app icon, lifted so it stays legible on glass in both appearances.
    public static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.64, green: 0.55, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0.42, green: 0.30, blue: 0.90, alpha: 1)
    })

    static let brandGradient = LinearGradient(
        colors: [Color(red: 0.55, green: 0.42, blue: 0.98), Color(red: 0.29, green: 0.20, blue: 0.62)],
        startPoint: .top, endPoint: .bottom
    )

    /// Corner radius of the menu bar panel.
    public static let panelRadius: CGFloat = 22
    /// Corner radius of the small floating menu next to the caret.
    public static let menuRadius: CGFloat = 14
    /// Room a floating glass shape needs around it for its own shadow.
    public static let glassMargin: CGFloat = 8

    static let rowRadius: CGFloat = 10
    static let groupRadius: CGFloat = 12
    static let hoverFill = Color.primary.opacity(0.08)
    static let groupFill = Color.primary.opacity(0.045)
    static let hairline = Color.primary.opacity(0.08)
}

/// The app mark: the letter «ї» on a violet key.
struct BrandGlyph: View {
    let size: CGFloat
    var isCircle = false

    var body: some View {
        Text(verbatim: "ї")
            .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(KlavomovaStyle.brandGradient, in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.22), lineWidth: max(0.5, size / 48)) }
            .accessibilityHidden(true)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: isCircle ? size / 2 : size * 0.26, style: .continuous)
    }
}

/// A shortcut drawn as a key.
struct Keycap: View {
    let title: String
    var isProminent = false

    var body: some View {
        Text(verbatim: title)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(
                isProminent ? AnyShapeStyle(.white.opacity(0.22)) : AnyShapeStyle(Color.primary.opacity(0.08)),
                in: .rect(cornerRadius: 6)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isProminent ? Color.white.opacity(0.25) : Color.primary.opacity(0.1), lineWidth: 0.5)
            }
            .foregroundStyle(isProminent ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
    }
}

/// Language code in a round badge, filled when it is the active layout.
struct LanguageBadge: View {
    let code: String
    var isActive = false
    var size: CGFloat = 28

    var body: some View {
        Text(verbatim: code)
            .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
            .foregroundStyle(isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .frame(width: size, height: size)
            .background(isActive ? AnyShapeStyle(KlavomovaStyle.accent) : AnyShapeStyle(Color.primary.opacity(0.1)), in: .circle)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Keyboard cursor drawn like the system focus ring. Shown only while the keyboard drives the surface.
    func keyboardCursor(_ isVisible: Bool, radius: CGFloat = KlavomovaStyle.rowRadius) -> some View {
        overlay {
            if isVisible {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Translucent backdrop for regular windows, so the desktop tints the surface under the controls.
public struct WindowBackdrop: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    public func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
