import AppKit
import KeySwitchCore
import SwiftUI

extension View {
    public func seasonalDecoration(_ effects: Set<SeasonalEffect>) -> some View {
        overlay(alignment: .top) {
            if !effects.isEmpty {
                SeasonalOverlay(effects: effects)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct SeasonalOverlay: NSViewRepresentable {
    let effects: Set<SeasonalEffect>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> SeasonalSurface {
        SeasonalSurface()
    }

    func updateNSView(_ view: SeasonalSurface, context: Context) {
        view.configure(effects: effects, reduceMotion: reduceMotion)
    }

    static func dismantleNSView(_ view: SeasonalSurface, coordinator: Void) {
        view.configure(effects: [], reduceMotion: true)
    }
}

final class SeasonalSurface: NSView {
    private var effects: Set<SeasonalEffect> = []
    private var reduceMotion = false
    private var garland = GarlandMotion()
    private var snow = SnowMotion()
    private var random = SystemRandomNumberGenerator()
    private var timer: Timer?
    private var previousFrame: ContinuousClock.Instant?
    private var elapsed = 0.0
    private var drawingSize = CGSize.zero
    private var hoverArea: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    isolated deinit {
        timer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    func configure(effects: Set<SeasonalEffect>, reduceMotion: Bool) {
        guard self.effects != effects || self.reduceMotion != reduceMotion else { return }
        if self.effects.contains(.garland) != effects.contains(.garland) || self.reduceMotion != reduceMotion {
            garland.resize(width: bounds.width)
        }
        if self.effects.contains(.snow) != effects.contains(.snow) || self.reduceMotion != reduceMotion {
            snow.resize(width: bounds.width)
        }
        let trackingChanged = self.effects.contains(.garland) != effects.contains(.garland)
        self.effects = effects
        self.reduceMotion = reduceMotion
        if trackingChanged { updateTrackingAreas() }
        updateAnimation()
        if effects.contains(.garland), let window {
            updatePointer(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }
        needsDisplay = true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: window)
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        }
        stopAnimation()
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowVisibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification, object: window
        )
        updateAnimation()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard drawingSize != bounds.size else { return }
        if drawingSize.width != bounds.width {
            garland.resize(width: bounds.width)
            snow.resize(width: bounds.width)
        }
        drawingSize = bounds.size
        updateTrackingAreas()
        updateAnimation()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        hoverArea = nil
        guard effects.contains(.garland), !bounds.isEmpty else { return }
        let area = NSTrackingArea(
            rect: NSRect(x: 0, y: 0, width: bounds.width, height: min(25, bounds.height)),
            options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved],
            owner: self, userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        updatePointer(convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        updatePointer(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        garland.point(at: nil, reduceMotion: reduceMotion)
        if reduceMotion { needsDisplay = true }
    }

    private func updatePointer(_ point: CGPoint) {
        let inside = bounds.contains(point) && point.y < 25
        garland.point(at: inside ? point : nil, reduceMotion: reduceMotion)
        if reduceMotion { needsDisplay = true }
    }

    @objc private func windowVisibilityChanged(_ notification: Notification) {
        updateAnimation()
    }

    @objc private func windowWillClose(_ notification: Notification) {
        stopAnimation()
    }

    private func updateAnimation() {
        guard !effects.isEmpty, !reduceMotion, !bounds.isEmpty,
              let window, window.isVisible, window.occlusionState.contains(.visible) else {
            stopAnimation()
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        timer.tolerance = 0.003
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopAnimation() {
        timer?.invalidate()
        timer = nil
        previousFrame = nil
    }

    private func step() {
        let now = ContinuousClock.now
        var seconds = 1.0 / 30
        if let previousFrame {
            let components = previousFrame.duration(to: now).components
            seconds = min(0.05, Double(components.seconds) + Double(components.attoseconds) / 1e18)
        }
        previousFrame = now
        elapsed += seconds
        if effects.contains(.garland) { garland.step(seconds: seconds) }
        if effects.contains(.snow) { snow.step(seconds: seconds, size: bounds.size, random: &random) }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if effects.contains(.snow) { drawSnow(in: context) }
        if effects.contains(.garland) { drawGarland(in: context) }
    }

    private static let bulbColors: [NSColor] = [
        NSColor(srgbRed: 1, green: 0.78, blue: 0.36, alpha: 1),
        NSColor(srgbRed: 0.97, green: 0.53, blue: 0.68, alpha: 1),
        NSColor(srgbRed: 0.45, green: 0.81, blue: 0.71, alpha: 1),
        NSColor(srgbRed: 0.71, green: 0.57, blue: 0.94, alpha: 1),
        NSColor(srgbRed: 1, green: 0.63, blue: 0.37, alpha: 1),
    ]

    private func drawGarland(in context: CGContext) {
        guard !garland.lamps.isEmpty else { return }
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: bounds.width, height: SnowMotion.edge))
        context.beginPath()
        context.move(to: CGPoint(x: 6, y: 2))
        for x in stride(from: CGFloat(7), through: bounds.width - 6, by: 2) {
            context.addLine(to: CGPoint(x: x, y: GarlandMotion.cableY(at: x, width: bounds.width)))
        }
        context.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.28).cgColor)
        context.setLineWidth(0.7)
        context.strokePath()

        for (index, lamp) in garland.lamps.enumerated() {
            context.saveGState()
            context.translateBy(x: lamp.anchor.x, y: lamp.anchor.y)
            context.rotate(by: lamp.angle)
            context.setFillColor(NSColor.labelColor.withAlphaComponent(0.42).cgColor)
            context.fill(CGRect(x: -0.5, y: 0, width: 1, height: 3.5))

            let pulse = reduceMotion ? 0.72 : 0.23 + 0.56 * pow(
                (1 + sin(elapsed * (1.8 + Double(index % 5) * 0.17) + Double(index) * 1.19)) / 2, 2
            )
            let emphasis = garland.emphasis(for: lamp)
            let brightness = pulse + (1 - pulse) * emphasis
            let color = Self.bulbColors[index % Self.bulbColors.count]
            let halo = 4 + 1.2 * emphasis
            context.setFillColor(color.withAlphaComponent(brightness * 0.23).cgColor)
            context.fillEllipse(in: CGRect(x: -halo, y: 5.5 - halo, width: 2 * halo, height: 2 * halo))
            context.setFillColor(color.withAlphaComponent(brightness).cgColor)
            context.fillEllipse(in: CGRect(x: -1.9, y: 3, width: 3.8, height: 4.8))
            context.restoreGState()
        }
        context.restoreGState()
    }

    private func drawSnow(in context: CGContext) {
        let width = bounds.width
        let height = bounds.height
        context.saveGState()
        context.clip(to: [
            CGRect(x: 0, y: 0, width: width, height: SnowMotion.edge),
            CGRect(x: 0, y: SnowMotion.edge, width: SnowMotion.gutter, height: max(0, height - SnowMotion.edge)),
            CGRect(x: width - SnowMotion.gutter, y: SnowMotion.edge, width: SnowMotion.gutter, height: max(0, height - SnowMotion.edge)),
        ])
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let snowColor = dark
            ? NSColor(srgbRed: 0.86, green: 0.94, blue: 1, alpha: 0.8)
            : NSColor(srgbRed: 0.33, green: 0.55, blue: 0.73, alpha: 0.72)
        context.setFillColor(snowColor.cgColor)

        for (index, storedDepth) in snow.depth.enumerated() {
            let depth = reduceMotion ? 0.85 + CGFloat((index * 7) % 5) * 0.45 : storedDepth
            guard depth > 0 else { continue }
            let x = SnowMotion.gutter + CGFloat(index) * SnowMotion.binWidth
            context.fillEllipse(in: CGRect(x: x, y: SnowMotion.edge - 1 - depth, width: 8.5, height: depth + 1))
        }
        if !reduceMotion {
            for flake in snow.flakes {
                let radius = flake.radius
                let x = flake.position.x + 1.3 * sin(flake.position.y / 12 + flake.drift)
                context.fillEllipse(in: CGRect(x: x - radius, y: flake.position.y - radius, width: 2 * radius, height: 2 * radius))
            }
        }
        context.restoreGState()
    }
}

public enum SeasonalLayout {
    /// Room the garland needs below the top edge of a surface.
    public static let garlandHeight: CGFloat = 24
}
