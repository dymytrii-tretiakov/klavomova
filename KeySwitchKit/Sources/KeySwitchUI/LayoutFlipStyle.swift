import AppKit
import SwiftUI

/// Shared look of LayoutFlip surfaces: one glass layer per surface, plain content on top of it.
public enum LayoutFlipStyle {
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

/// The app mark: the app's own icon, so every surface shows the same glass key with «ї».
struct BrandGlyph: View {
    /// Side of the visible icon shape.
    let size: CGFloat

    /// A macOS icon keeps a margin around its shape (824 of 1024 px), so the image is drawn larger than `size`.
    private static let canvasScale: CGFloat = 1024 / 824

    var body: some View {
        // Observed, so the mark is drawn again when the season dresses or undresses it.
        Image(nsImage: BrandMark.shared.image)
            .resizable()
            .interpolation(.high)
            .frame(width: size * Self.canvasScale, height: size * Self.canvasScale)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Dresses the app's icon for the season: a cap of snow on the key. Whatever the running app draws with its icon
/// follows — the mark in its windows, alerts, the About panel. The icon Finder and notifications show is read from
/// the signed bundle and stays as shipped.
@MainActor
@Observable
public final class BrandMark {
    public static let shared = BrandMark()

    public private(set) var isSeasonal = false

    /// The mark as the app's own views draw it.
    public private(set) var image = BrandMark.plain

    public func setSeasonal(_ seasonal: Bool) {
        guard seasonal != isSeasonal else { return }
        image = seasonal ? Self.capped(Self.plain) : Self.plain
        // Clearing the image hands the bundle's own icon back.
        NSApplication.shared.applicationIconImage = seasonal ? image : nil
        isSeasonal = seasonal
    }

    /// The icon as the bundle ships it, read from the asset catalog. The system's icon cache is not asked: a stale
    /// entry there answers with a blank placeholder (seen at 64 to 128 px for a rebuilt Debug bundle), and an image
    /// drawn from it would keep the placeholder.
    private static let plain: NSImage = {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconName") as? String
        return name.flatMap { Bundle.main.image(forResource: $0) } ?? NSApplication.shared.applicationIconImage
    }()

    /// The icon with snow lying on its top edge. Drawn on demand, so it stays sharp at every size.
    static func capped(_ icon: NSImage) -> NSImage {
        NSImage(size: NSSize(width: 1024, height: 1024), flipped: true) { canvas in
            icon.draw(in: canvas, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            let margin = canvas.width * 100 / 1024
            let cap = snowCap(on: canvas.insetBy(dx: margin, dy: margin))
            guard let context = NSGraphicsContext.current?.cgContext else { return false }

            // The snow shades the icon under it, and nothing beside it: the shadow is kept inside the icon's shape.
            let shape = canvas.insetBy(dx: margin, dy: margin)
            context.saveGState()
            context.addPath(CGPath(
                roundedRect: shape, cornerWidth: shape.width * 0.225, cornerHeight: shape.width * 0.225, transform: nil
            ))
            context.clip()
            context.setShadow(
                offset: CGSize(width: 0, height: canvas.height * 0.014), blur: canvas.height * 0.03,
                color: CGColor(gray: 0, alpha: 0.32)
            )
            context.addPath(cap)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fillPath()
            context.restoreGState()

            context.addPath(cap)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fillPath()

            // Cold shade gathering towards the underside gives the snow some body.
            context.saveGState()
            context.addPath(cap)
            context.clip()
            let box = cap.boundingBoxOfPath
            if let shade = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                colors: [
                    CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                    CGColor(srgbRed: 0.8, green: 0.89, blue: 1, alpha: 1),
                ] as CFArray,
                locations: [0.45, 1]
            ) {
                context.drawLinearGradient(
                    shade, start: CGPoint(x: box.midX, y: box.minY), end: CGPoint(x: box.midX, y: box.maxY),
                    options: []
                )
            }
            // A faint cold rim, so the cap keeps its outline on a white window. Half of the line falls outside the
            // clip.
            context.addPath(cap)
            context.setStrokeColor(CGColor(srgbRed: 0.5, green: 0.64, blue: 0.86, alpha: 0.5))
            context.setLineWidth(canvas.width * 0.012)
            context.strokePath()
            context.restoreGState()
            return true
        }
    }

    /// Snow on the top edge of the icon shape `shape`, in a canvas whose y axis points down: two mounds rising a
    /// little above the edge, hanging over both rounded corners, with an uneven underside.
    static func snowCap(on shape: CGRect) -> CGPath {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: shape.minX + x * shape.width, y: shape.minY + y * shape.height)
        }
        let curves: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (-0.08, 0.06, -0.02, -0.025, 0.10, -0.03), (0.17, -0.085, 0.36, -0.1, 0.48, -0.065),
            (0.60, -0.1, 0.80, -0.085, 0.89, -0.03), (1.02, -0.025, 1.08, 0.06, 1.035, 0.125),
            (0.99, 0.18, 0.89, 0.19, 0.84, 0.148), (0.79, 0.105, 0.72, 0.11, 0.67, 0.143),
            (0.61, 0.182, 0.46, 0.182, 0.40, 0.14), (0.35, 0.105, 0.28, 0.1, 0.23, 0.143),
            (0.17, 0.195, 0.03, 0.187, -0.035, 0.125),
        ]
        let path = CGMutablePath()
        path.move(to: point(-0.035, 0.125))
        for curve in curves {
            path.addCurve(
                to: point(curve.4, curve.5), control1: point(curve.0, curve.1), control2: point(curve.2, curve.3)
            )
        }
        path.closeSubpath()
        return path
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
            .background(isActive ? AnyShapeStyle(LayoutFlipStyle.accent) : AnyShapeStyle(Color.primary.opacity(0.1)), in: .circle)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Keyboard cursor drawn like the system focus ring. Shown only while the keyboard drives the surface.
    func keyboardCursor(_ isVisible: Bool, radius: CGFloat = LayoutFlipStyle.rowRadius) -> some View {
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
