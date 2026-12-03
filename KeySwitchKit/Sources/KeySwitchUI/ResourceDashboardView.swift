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

    @State private var selected: ResourceIndicator = .cpu
    @FocusState private var focusedMetric: ResourceIndicator?

    public init(
        enabled: Set<ResourceIndicator>, sample: SystemResourceSnapshot?, pressure: ResourceMemoryPressure?,
        diskRates: ResourceDiskRates?, history: ResourceHistory, timestamp: ContinuousClock.Instant,
        setEnabled: @escaping (Bool, ResourceIndicator) -> Void
    ) {
        self.enabled = enabled
        self.sample = sample
        self.pressure = pressure
        self.diskRates = diskRates
        self.history = history
        self.timestamp = timestamp
        self.setEnabled = setEnabled
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mac Resources")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            GlassEffectContainer(spacing: 5) {
                HStack(spacing: 8) {
                    ForEach(ResourceIndicator.allCases) { indicator in
                        metricButton(indicator)
                    }
                }
                .onMoveCommand(perform: moveSelection)
            }

            details
                .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
                .padding(12)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))

            HStack(spacing: 4) {
                ForEach(ResourceIndicator.allCases) { indicator in
                    Toggle(indicator.name, isOn: Binding(
                        get: { enabled.contains(indicator) },
                        set: { setEnabled($0, indicator) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(Text("Show \(indicator.name) in menu bar"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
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
            VStack(spacing: 4) {
                ring(fraction, color: Color(nsColor: indicator.ringColor))
                    .accessibilityHidden(true)
                Text(indicator.name).font(.caption.weight(.semibold))
                Text(fraction.map(percent) ?? "—")
                    .font(.headline.monospacedDigit())
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .glassEffect(
                .regular.tint(active ? Color.accentColor.opacity(0.26) : nil).interactive(),
                in: .rect(cornerRadius: 13)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .strokeBorder(active ? Color.accentColor : .clear, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(.rect(cornerRadius: 13))
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focusedMetric, equals: indicator)
        .accessibilityLabel(Text(indicator.name))
        .accessibilityValue(fraction.map { Text(percent($0)) } ?? (isEnabled ? Text("Unavailable") : Text("Off")))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func ring(_ fraction: Double?, color: Color) -> some View {
        ZStack {
            Circle().strokeBorder(.secondary.opacity(0.35), lineWidth: 2)
            if let fraction {
                Circle().trim(from: 0, to: min(1, fraction)).stroke(
                    color, style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                .padding(1)
                .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: 25, height: 25)
    }

    @ViewBuilder private var details: some View {
        if !enabled.contains(selected) {
            Text("\(selected.name) is off.")
        } else {
            VStack(spacing: 6) {
                switch selected {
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
            Text(name)
            Spacer()
            if let value {
                Text(value).fontWeight(.medium).monospacedDigit()
            } else {
                Text("Unavailable")
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func chart(_ indicator: ResourceIndicator) -> some View {
        let segments = history.segments(for: indicator, endingAt: timestamp)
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
                context.stroke(grid, with: .color(.secondary.opacity(0.22)), lineWidth: 1)
                let color = Color(nsColor: indicator.ringColor)
                for points in segments {
                    var line = Path()
                    for (index, point) in points.enumerated() {
                        let position = CGPoint(x: 2 + width * point.time, y: 2 + height * (1 - point.fraction))
                        if points.count == 1 {
                            context.fill(
                                Path(ellipseIn: CGRect(x: position.x - 1.5, y: position.y - 1.5, width: 3, height: 3)),
                                with: .color(color)
                            )
                        } else if index == 0 {
                            line.move(to: position)
                        } else {
                            line.addLine(to: position)
                        }
                    }
                    context.stroke(line, with: .color(color), lineWidth: 1.4)
                }
            }
            .frame(height: 48)

            HStack {
                Text("−5 min")
                Spacer()
                Text("0–100%")
                Spacer()
                Text("Now")
            }
            .font(.caption2)
        }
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

public enum ResourceStatusImage {
    @MainActor public static func make(
        enabled: Set<ResourceIndicator>, sample: SystemResourceSnapshot?, appearance: NSAppearance,
        leadingIcon: NSImage? = nil
    ) -> NSImage? {
        let visible = ResourceIndicator.allCases.filter { enabled.contains($0) }
        guard !visible.isEmpty else { return nil }
        let inset = leadingIcon.map { $0.size.width + 4 } ?? 0
        let size = NSSize(width: inset + 13 + 16 * CGFloat(visible.count - 1), height: 17)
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
                    let x = inset + 6.5 + 16 * CGFloat(index)
                    let rect = CGRect(x: x - 5.25, y: 3.25, width: 10.5, height: 10.5)
                    let track = NSBezierPath(ovalIn: rect)
                    track.lineWidth = 1.5
                    NSColor.labelColor.withAlphaComponent(0.35).setStroke()
                    track.stroke()
                    if let fraction = indicator.fraction(in: sample) {
                        guard fraction > 0 else { continue }
                        let progress = NSBezierPath()
                        progress.appendArc(
                            withCenter: CGPoint(x: x, y: 8.5), radius: 5.25, startAngle: 90,
                            endAngle: 90 - 360 * min(1, fraction), clockwise: true
                        )
                        progress.lineWidth = 1.6
                        progress.lineCapStyle = .round
                        indicator.ringColor.setStroke()
                        progress.stroke()
                    } else {
                        let mark = NSBezierPath()
                        mark.move(to: CGPoint(x: x - 1.6, y: 8.5))
                        mark.line(to: CGPoint(x: x + 1.6, y: 8.5))
                        mark.lineWidth = 1.25
                        NSColor.labelColor.withAlphaComponent(0.65).setStroke()
                        mark.stroke()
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
}
