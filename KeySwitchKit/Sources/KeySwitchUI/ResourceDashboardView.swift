import AppKit
import KeySwitchCore
import SwiftUI

public struct ResourceDashboardView: View {
    private let enabled: Set<ResourceIndicator>
    private let sample: SystemResourceSnapshot?
    private let pressure: ResourceMemoryPressure?
    private let diskRates: ResourceDiskRates?
    private let history: ResourceHistory
    private let timestamp: ContinuousClock.Instant
    private let setEnabled: (Bool, ResourceIndicator) -> Void
    private let back: (() -> Void)?

    @State private var selected: ResourceIndicator = .cpu
    @FocusState private var focusedMetric: ResourceIndicator?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        enabled: Set<ResourceIndicator>, sample: SystemResourceSnapshot?, pressure: ResourceMemoryPressure?,
        diskRates: ResourceDiskRates?, history: ResourceHistory, timestamp: ContinuousClock.Instant,
        setEnabled: @escaping (Bool, ResourceIndicator) -> Void, back: (() -> Void)? = nil
    ) {
        self.enabled = enabled
        self.sample = sample
        self.pressure = pressure
        self.diskRates = diskRates
        self.history = history
        self.timestamp = timestamp
        self.setEnabled = setEnabled
        self.back = back
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let back {
                    Button(action: back) {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(0.08), in: .circle)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Back to Menu"))
                }
                Text("Mac Resources")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }

            HStack(spacing: 8) {
                ForEach(ResourceIndicator.allCases) { indicator in
                    metricButton(indicator)
                }
            }
            .onMoveCommand(perform: moveSelection)

            // Every page is laid out at once so the card keeps the height of the tallest one and the panel
            // does not resize when the selection changes.
            ZStack(alignment: .top) {
                ForEach(ResourceIndicator.allCases) { indicator in
                    details(for: indicator)
                        .opacity(indicator == selected ? 1 : 0)
                        .accessibilityHidden(indicator != selected)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(12)
            .background(LayoutFlipStyle.groupFill, in: .rect(cornerRadius: 14))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selected)

            VStack(alignment: .leading, spacing: 6) {
                Text("Show in Menu Bar")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    ForEach(ResourceIndicator.allCases) { indicator in
                        Toggle(isOn: Binding(
                            get: { enabled.contains(indicator) },
                            set: { setEnabled($0, indicator) }
                        )) {
                            Text(verbatim: indicator.name).font(.subheadline.weight(.medium))
                        }
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(indicator.color)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("Show \(indicator.name) in menu bar"))
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .onAppear { focusedMetric = selected }
    }

    private func metricButton(_ indicator: ResourceIndicator) -> some View {
        let isEnabled = enabled.contains(indicator)
        let fraction = isEnabled ? indicator.fraction(in: sample) : nil
        let active = selected == indicator
        return Button {
            selected = indicator
            focusedMetric = indicator
        } label: {
            VStack(spacing: 7) {
                ResourceRing(fraction: fraction, color: indicator.color, lineWidth: 5)
                    .frame(width: 46, height: 46)
                    .overlay {
                        Text(fraction.map { String(Int(($0 * 100).rounded())) } ?? "–")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .accessibilityHidden(true)
                Text(verbatim: indicator.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(active ? .primary : .secondary)
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(
                active ? AnyShapeStyle(indicator.color.opacity(0.16)) : AnyShapeStyle(LayoutFlipStyle.groupFill),
                in: .rect(cornerRadius: 14)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    // Focus can sit on a tile that is not the selected one (Tab), so it is outlined on its own.
                    .strokeBorder(
                        focusedMetric == indicator ? indicator.color : (active ? indicator.color.opacity(0.55) : .clear),
                        lineWidth: focusedMetric == indicator ? 2 : 1
                    )
                    .allowsHitTesting(false)
            }
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focusedMetric, equals: indicator)
        // The system ring is drawn outside the page and outlives its transition, so the tile outlines itself.
        .focusEffectDisabled()
        .animation(.snappy(duration: 0.2), value: active)
        .animation(.smooth, value: fraction)
        .accessibilityLabel(Text(indicator.name))
        .accessibilityValue(fraction.map { Text(percent($0)) } ?? (isEnabled ? Text("Unavailable") : Text("Off")))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private func details(for indicator: ResourceIndicator) -> some View {
        if !enabled.contains(indicator) {
            Text("\(indicator.name) is off.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 7) {
                switch indicator {
                case .cpu:
                    row("User", sample?.cpu.map { percent($0.user) })
                    row("System", sample?.cpu.map { percent($0.system) })
                    row("Idle", sample?.cpu.map { percent($0.idle) })
                    chart(.cpu)
                case .ram:
                    row("Physical memory used", sample?.memory.map {
                        let used = capacity($0.usedBytes, style: .memory)
                        let total = capacity($0.totalBytes, style: .memory)
                        return String(localized: "\(used) of \(total)")
                    })
                    row("Memory pressure", pressureName)
                    chart(.ram)
                case .ssd:
                    row("Used", sample?.storage.map { capacity($0.usedBytes) })
                    row("Available", sample?.storage.map { capacity($0.availableBytes) })
                    row("Read", diskRates.map { rate($0.readBytesPerSecond) })
                    row("Write", diskRates.map { rate($0.writtenBytesPerSecond) })
                }
            }
        }
    }

    private func row(_ name: LocalizedStringKey, _ value: String?) -> some View {
        HStack {
            Text(name).foregroundStyle(.secondary)
            Spacer()
            if let value {
                Text(value).fontWeight(.medium).monospacedDigit()
            } else {
                Text("Unavailable").foregroundStyle(.tertiary)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func chart(_ indicator: ResourceIndicator) -> some View {
        let segments = history.segments(for: indicator, endingAt: timestamp)
        let color = indicator.color
        return VStack(spacing: 3) {
            Canvas { context, size in
                let height = max(0, size.height - 4)
                let width = max(0, size.width - 4)
                var grid = Path()
                for fraction in [0.0, 0.5, 1.0] {
                    let y = fraction * height + 2
                    grid.move(to: CGPoint(x: 2, y: y))
                    grid.addLine(to: CGPoint(x: width + 2, y: y))
                }
                context.stroke(grid, with: .color(.primary.opacity(0.1)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                let fill = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [color.opacity(0.34), color.opacity(0.02)]),
                    startPoint: CGPoint(x: 0, y: 2), endPoint: CGPoint(x: 0, y: height + 2)
                )
                for points in segments {
                    let positions = points.map {
                        CGPoint(x: 2 + width * $0.time, y: 2 + height * (1 - $0.fraction))
                    }
                    guard let first = positions.first, let last = positions.last else { continue }
                    if positions.count == 1 {
                        context.fill(
                            Path(ellipseIn: CGRect(x: first.x - 1.5, y: first.y - 1.5, width: 3, height: 3)),
                            with: .color(color)
                        )
                        continue
                    }
                    var line = Path()
                    line.move(to: first)
                    positions.dropFirst().forEach { line.addLine(to: $0) }
                    var area = line
                    area.addLine(to: CGPoint(x: last.x, y: height + 2))
                    area.addLine(to: CGPoint(x: first.x, y: height + 2))
                    area.closeSubpath()
                    context.fill(area, with: fill)
                    context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(height: 50)

            HStack {
                Text("−5 min")
                Spacer()
                Text("0–100%")
                Spacer()
                Text("Now")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(indicator.name) over the last five minutes"))
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        let indicators = ResourceIndicator.allCases
        guard let index = indicators.firstIndex(of: selected) else { return }
        let offset: Int
        switch direction {
        case .left: offset = -1
        case .right: offset = 1
        default: return
        }
        selected = indicators[(index + offset + indicators.count) % indicators.count]
        focusedMetric = selected
    }

    private var pressureName: String? {
        switch pressure {
        case .normal: String(localized: "Normal")
        case .warning: String(localized: "Warning")
        case .critical: String(localized: "Critical")
        case nil: nil
        }
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)))
    }

    private func capacity(_ bytes: UInt64, style: ByteCountFormatter.CountStyle = .file) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: style)
    }

    private func rate(_ bytes: Double) -> String {
        let amount = capacity(UInt64(exactly: bytes.rounded()) ?? UInt64(Int64.max))
        return String(localized: "\(amount)/s")
    }
}

/// Usage gauge: a track with a rounded arc that starts at twelve o'clock.
struct ResourceRing: View {
    let fraction: Double?
    let color: Color
    var lineWidth: CGFloat = 4

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: lineWidth)
            if let fraction {
                Circle()
                    .trim(from: 0, to: max(0.001, min(1, fraction)))
                    .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(lineWidth / 2)
    }
}

public enum ResourceStatusImage {
    private static let diameter: CGFloat = 19
    private static let gap: CGFloat = 4
    private static let height: CGFloat = 22

    /// Menu bar image: the app mark followed by one gauge per enabled resource with its percentage inside.
    @MainActor public static func make(
        enabled: Set<ResourceIndicator>, sample: SystemResourceSnapshot?, appearance: NSAppearance,
        leadingIcon: NSImage? = nil
    ) -> NSImage? {
        let visible = ResourceIndicator.allCases.filter { enabled.contains($0) }
        guard !visible.isEmpty else { return nil }
        let inset = leadingIcon.map { $0.size.width + 6 } ?? 0
        let size = NSSize(
            width: inset + diameter * CGFloat(visible.count) + gap * CGFloat(visible.count - 1) + 1, height: height
        )
        return NSImage(size: size, flipped: false) { _ in
            appearance.performAsCurrentDrawingAppearance {
                if let leadingIcon {
                    let rect = CGRect(
                        x: 0, y: (size.height - leadingIcon.size.height) / 2,
                        width: leadingIcon.size.width, height: leadingIcon.size.height
                    )
                    leadingIcon.draw(in: rect)
                    if let context = NSGraphicsContext.current?.cgContext {
                        context.saveGState()
                        context.setBlendMode(.sourceAtop)
                        context.setFillColor(NSColor.labelColor.cgColor)
                        context.fill(rect)
                        context.restoreGState()
                    }
                }
                for (index, indicator) in visible.enumerated() {
                    let lineWidth: CGFloat = 2.2
                    let radius = (diameter - lineWidth) / 2
                    let center = CGPoint(
                        x: inset + diameter / 2 + 0.5 + (diameter + gap) * CGFloat(index), y: size.height / 2
                    )
                    let track = NSBezierPath(ovalIn: CGRect(
                        x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius
                    ))
                    track.lineWidth = lineWidth
                    NSColor.labelColor.withAlphaComponent(0.22).setStroke()
                    track.stroke()
                    let fraction = indicator.fraction(in: sample)
                    if let fraction, fraction > 0 {
                        let progress = NSBezierPath()
                        progress.appendArc(
                            withCenter: center, radius: radius, startAngle: 90,
                            endAngle: 90 - 360 * min(1, fraction), clockwise: true
                        )
                        progress.lineWidth = lineWidth
                        progress.lineCapStyle = .round
                        indicator.ringColor.setStroke()
                        progress.stroke()
                    }
                    let label = fraction.map { String(Int((min(1, max(0, $0)) * 100).rounded())) } ?? "–"
                    let font = NSFont.monospacedDigitSystemFont(ofSize: label.count > 2 ? 6 : 8, weight: .semibold)
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: [
                        .font: font, .foregroundColor: NSColor.labelColor, .kern: label.count > 2 ? -0.3 : 0,
                    ]))
                    if let context = NSGraphicsContext.current?.cgContext {
                        // Centre the inked glyphs, not the line box, so the number sits in the middle of the ring.
                        context.textPosition = .zero
                        let ink = CTLineGetImageBounds(line, context)
                        context.textPosition = CGPoint(x: center.x - ink.midX, y: center.y - ink.midY)
                        CTLineDraw(line, context)
                    }
                }
            }
            return true
        }
    }
}

extension ResourceIndicator {
    fileprivate var ringColor: NSColor {
        switch self {
        case .cpu: .systemPurple
        case .ram: .systemTeal
        case .ssd: .systemOrange
        }
    }

    var color: Color { Color(nsColor: ringColor) }
}
