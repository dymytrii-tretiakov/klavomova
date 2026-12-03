import KeySwitchCore
import SwiftUI

/// The card that introduces the seasonal effects when their season starts. It hangs under the menu bar icon
/// without taking focus and stays until the user answers it, so the feature cannot pass unnoticed.
public struct SeasonalIntroView: View {
    private let effects: Set<SeasonalEffect>
    private let toggle: (SeasonalEffect) -> Void
    private let close: () -> Void

    public init(effects: Set<SeasonalEffect>, toggle: @escaping (SeasonalEffect) -> Void, close: @escaping () -> Void) {
        self.effects = effects
        self.toggle = toggle
        self.close = close
    }

    public var body: some View {
        VStack(spacing: 14) {
            SeasonalIntroArt()
                .frame(height: 92)
                .clipShape(.rect(cornerRadius: LayoutFlipStyle.groupRadius))
                .accessibilityHidden(true)

            VStack(spacing: 5) {
                Text("Garland and snow are here")
                    .font(.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Decorate your desktop until 15 January. You can change this any time in the LayoutFlip menu.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                row(.garland, "Garland", symbol: "lightbulb.max")
                Rectangle()
                    .fill(LayoutFlipStyle.hairline)
                    .frame(height: 1)
                    .padding(.leading, 46)
                row(.snow, "Snow", symbol: "snowflake")
            }
            .background(LayoutFlipStyle.groupFill, in: .rect(cornerRadius: LayoutFlipStyle.groupRadius))

            Button(action: close) {
                Text(effects.isEmpty ? "Not Now" : "Done")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .padding(14)
        .frame(width: 320)
        .tint(LayoutFlipStyle.accent)
        .animation(.snappy(duration: 0.2), value: effects)
    }

    private func row(_ effect: SeasonalEffect, _ title: LocalizedStringKey, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.08), in: .circle)
                .accessibilityHidden(true)
            Text(title)
            Spacer(minLength: 8)
            Toggle(isOn: Binding(
                get: { effects.contains(effect) },
                set: { if $0 != effects.contains(effect) { toggle(effect) } }
            )) {
                Text(title)
            }
            .toggleStyle(.switch)
            .labelsHidden()
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
    }
}

/// A small night scene: a string of lights across the top and snow drifting down.
private struct SeasonalIntroArt: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bulbColors: [Color] = [
        Color(red: 1, green: 0.78, blue: 0.36), Color(red: 1, green: 0.45, blue: 0.55),
        Color(red: 0.42, green: 0.95, blue: 0.75), Color(red: 0.66, green: 0.55, blue: 1),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                Self.draw(&context, size: size, time: time)
            }
        }
        .background(LinearGradient(
            colors: [Color(red: 0.09, green: 0.08, blue: 0.22), Color(red: 0.27, green: 0.16, blue: 0.42)],
            startPoint: .top, endPoint: .bottom
        ))
    }

    private static func noise(_ index: Int, _ salt: Int) -> Double {
        let value = sin(Double(index) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return value - floor(value)
    }

    private static func draw(_ context: inout GraphicsContext, size: CGSize, time: Double) {
        // Snow first, so the lights glow over it.
        for index in 0..<46 {
            let a = noise(index, 1), b = noise(index, 2), c = noise(index, 3)
            let fall = (b * size.height + time * (9 + 16 * c)).truncatingRemainder(dividingBy: size.height + 8) - 4
            let x = a * size.width + 5 * sin(time * (0.6 + c) + a * 9)
            let side = 1.2 + 2.2 * c
            context.fill(
                Path(ellipseIn: CGRect(x: x - side / 2, y: fall - side / 2, width: side, height: side)),
                with: .color(.white.opacity(0.35 + 0.55 * c))
            )
        }

        // The wire sags between four hooks; bulbs hang at even steps along it.
        let spans = 4
        let spanWidth = size.width / CGFloat(spans)
        let top: CGFloat = 10, sag: CGFloat = 16
        var wire = Path()
        wire.move(to: CGPoint(x: 0, y: top))
        for span in 0..<spans {
            let start = CGFloat(span) * spanWidth
            wire.addQuadCurve(
                to: CGPoint(x: start + spanWidth, y: top), control: CGPoint(x: start + spanWidth / 2, y: top + 2 * sag)
            )
        }
        context.stroke(wire, with: .color(.white.opacity(0.35)), lineWidth: 1)

        var glow = context
        glow.blendMode = .plusLighter
        let perSpan = 3
        for bulb in 0..<(spans * perSpan) {
            let along = (CGFloat(bulb % perSpan) + 0.5) / CGFloat(perSpan)
            let x = (CGFloat(bulb / perSpan) + along) * spanWidth
            // The quadratic curve's height at `along`.
            let y = top + 4 * sag * along * (1 - along) + 5
            let color = bulbColors[bulb % bulbColors.count]
            let level = 0.55 + 0.45 * sin(time * (1.1 + 0.5 * noise(bulb, 7)) + Double(bulb) * 1.7)
            let halo = 13 + 5 * level
            glow.fill(
                Path(ellipseIn: CGRect(x: x - halo, y: y - halo, width: 2 * halo, height: 2 * halo)),
                with: .radialGradient(
                    Gradient(colors: [color.opacity(0.55 * level), color.opacity(0)]),
                    center: CGPoint(x: x, y: y), startRadius: 0, endRadius: halo
                )
            )
            context.fill(
                Path(ellipseIn: CGRect(x: x - 3, y: y - 4, width: 6, height: 8)),
                with: .color(color.opacity(0.75 + 0.25 * level))
            )
        }
    }
}
