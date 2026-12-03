import AppKit
import KeySwitchCore
import Observation
import SwiftUI

public struct CleaningSetupView: View {
    @Binding private var selection: CleaningDuration
    private let message: String?
    private let isStarting: Bool
    private let start: () -> Void
    private let cancel: () -> Void

    public init(
        selection: Binding<CleaningDuration>, message: String?, isStarting: Bool,
        start: @escaping () -> Void, cancel: @escaping () -> Void
    ) {
        _selection = selection
        self.message = message
        self.isStarting = isStarting
        self.start = start
        self.cancel = cancel
    }

    public var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "keyboard")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 68, height: 68)
                .background(LayoutFlipStyle.brandGradient, in: .circle)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.yellow)
                        .symbolEffect(.variableColor.iterative, options: .repeat(.continuous))
                        .offset(x: 9, y: -7)
                }
                .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Keyboard Cleaning")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Cleaning temporarily disables the keyboard and trackpad. The dark screen makes dust easier to see.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(CleaningDuration.allCases) { option in
                        durationButton(option)
                    }
                }
            }
            .disabled(isStarting)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Duration"))

            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button(action: cancel) {
                    Text("Cancel").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .keyboardShortcut(.cancelAction)
                Button(action: start) {
                    Text("Start Cleaning").fontWeight(.semibold).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(LayoutFlipStyle.accent)
                .keyboardShortcut(.defaultAction)
                .disabled(isStarting)
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 22)
        .padding(.top, 10)
        .frame(width: 400)
        .onMoveCommand { direction in
            switch direction {
            case .left: move(by: -1)
            case .right: move(by: 1)
            default: break
            }
        }
    }

    private func durationButton(_ option: CleaningDuration) -> some View {
        let selected = option == selection
        return Button {
            selection = option
        } label: {
            Text("\(option.rawValue) sec")
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(.rect(cornerRadius: 16))
                .glassEffect(
                    .regular.tint(selected ? LayoutFlipStyle.accent : nil).interactive(), in: .rect(cornerRadius: 16)
                )
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func move(by offset: Int) {
        let options = CleaningDuration.allCases
        guard !isStarting, let current = options.firstIndex(of: selection),
              options.indices.contains(current + offset) else { return }
        selection = options[current + offset]
    }
}


@Observable @MainActor
public final class CleaningScreenModel {
    /// How the cover leaves: a hole opening from the typed command, or the ink pulling back to the menu bar.
    public enum Ending: Sendable {
        case unlocked, dismissed
    }

    public let deadline: ContinuousClock.Instant
    public let duration: Duration
    public var progress = CleaningUnlockProgress()
    /// Set when input is live again; the screens play their closing animation before the host removes them.
    public var ending: Ending?

    public init(deadline: ContinuousClock.Instant, duration: Duration) {
        self.deadline = deadline
        self.duration = duration
    }

    public static func closingTime(for ending: Ending) -> Duration {
        switch ending {
        case .unlocked: .milliseconds(1000)
        case .dismissed: .milliseconds(760)
        }
    }
}

private enum CleaningPalette {
    static let violet = Color(red: 0.62, green: 0.50, blue: 1)
    static let glow = Color(red: 0.45, green: 0.78, blue: 1)
    static let mint = Color(red: 0.40, green: 0.96, blue: 0.78)
    static let warm = Color(red: 1, green: 0.72, blue: 0.38)
    static let hot = Color(red: 1, green: 0.38, blue: 0.48)
    static let miss = Color(red: 1, green: 0.32, blue: 0.36)
}

/// Stable pseudo-random value in 0..<1, so particles keep their place from frame to frame.
private func cleaningNoise(_ index: Int, _ salt: Int) -> Double {
    let value = sin(Double(index) * 12.9898 + Double(salt) * 78.233) * 43758.5453
    return value - floor(value)
}

/// Full-screen cover. The desktop frosts over, ink floods out of `origin` behind a glowing front, and the
/// countdown assembles on top. It ends on pure black because the dark surface is what makes dust visible.
public struct CleaningScreen: View {
    private let model: CleaningScreenModel
    private let origin: UnitPoint
    private let home: UnitPoint

    @State private var openedAt: Date?
    @State private var endedAt: Date?
    @State private var isSettled = false
    @State private var cover = 0.0
    @State private var frost = 0.0
    @State private var showsRing = false
    @State private var showsTimer = false
    @State private var showsKeys = false
    @State private var showsHint = false
    @State private var leaves = false
    @State private var keyRowCenter = CGPoint.zero
    /// Reduce Motion as it was when the cover opened. The curtain has two separate drawing paths, and switching
    /// between them mid-session would drop the cover, so a change of the setting waits for the next cleaning.
    @State private var isStill = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let coverTime = 1.25
    private static let dustTime = 2.4
    private nonisolated static let space = "cleaning"

    /// - Parameters:
    ///   - origin: where the ink pours from.
    ///   - home: where it pulls back to when cleaning ends on its own; defaults to `origin`.
    public init(model: CleaningScreenModel, origin: UnitPoint = .center, home: UnitPoint? = nil) {
        self.model = model
        self.origin = origin
        self.home = home ?? origin
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                curtain
                content
                    .opacity(leaves ? 0 : 1)
                    .scaleEffect(leaves && !isStill ? (model.ending == .unlocked ? 1.14 : 0.9) : 1)
                    .blur(radius: leaves && !isStill ? 12 : 0)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .coordinateSpace(.named(Self.space))
        }
        .ignoresSafeArea()
        .onAppear(perform: open)
        .onChange(of: model.ending) { _, ending in
            if let ending { close(ending) }
        }
    }

    // MARK: Curtain

    @ViewBuilder private var curtain: some View {
        if isStill {
            Color.black.opacity(cover)
        } else if isSettled {
            // Nothing animates once the screen is covered: a flat fill costs nothing and cannot leak light.
            Color.black
        } else {
            ZStack {
                Frost()
                    .opacity(frost)
                    .accessibilityHidden(true)
                TimelineView(.animation) { timeline in
                    Canvas { context, size in
                        guard let phase = phase(at: timeline.date) else { return }
                        Self.drawCurtain(&context, size: size, phase: phase, origin: origin, home: home)
                    }
                }
            }
        }
    }

    /// Where the curtain is in its life; times are seconds since that phase began.
    enum CurtainPhase {
        case opening(Double)
        case unlocking(Double, from: CGPoint?)
        case dismissing(Double)
    }

    private func phase(at now: Date) -> CurtainPhase? {
        guard let openedAt else { return nil }
        guard let endedAt, let ending = model.ending else { return .opening(now.timeIntervalSince(openedAt)) }
        let time = now.timeIntervalSince(endedAt)
        switch ending {
        case .unlocked: return .unlocking(time, from: keyRowCenter == .zero ? nil : keyRowCenter)
        case .dismissed: return .dismissing(time)
        }
    }

    static func drawCurtain(
        _ context: inout GraphicsContext, size: CGSize, phase: CurtainPhase, origin: UnitPoint, home: UnitPoint
    ) {
        let bounds = CGRect(origin: .zero, size: size)
        let time: Double
        switch phase {
        case .opening(let seconds):
            time = seconds
        case .unlocking(let seconds, let source):
            do {
                let time = seconds
                let center = source ?? CGPoint(x: size.width / 2, y: size.height * 0.62)
                let progress = Self.easeInOut((time - 0.12) / 0.8)
                let radius = progress * Self.reach(from: center, in: size) * 1.2
                var sheet = Path(bounds)
                guard radius > 0.5 else {
                    context.fill(sheet, with: .color(.black))
                    return
                }
                let hole = Self.blob(center: center, radius: radius, time: time, wobble: 1 - progress, seed: 4.2)
                sheet.addPath(hole)
                context.fill(sheet, with: .color(.black), style: FillStyle(eoFill: true))
                let strength = pow(max(0, 1 - progress), 0.6)
                let colors = [CleaningPalette.mint, CleaningPalette.glow, .white, CleaningPalette.mint, CleaningPalette.violet]
                Self.drawRim(&context, path: hole, center: center, time: time, strength: strength, colors: colors)
                Self.drawSparks(
                    &context, center: center, radius: radius, time: time, strength: strength, bounds: bounds,
                    colors: [CleaningPalette.mint, .white, CleaningPalette.glow]
                )
            }
            return
        case .dismissing(let seconds):
            do {
                let time = seconds
                let center = CGPoint(x: home.x * size.width, y: home.y * size.height)
                let travel = min(1, max(0, time / 0.62))
                let remaining = 1 - travel * travel * travel
                let radius = remaining * Self.reach(from: center, in: size) * 1.05
                guard radius > 0.5 else { return }
                let ink = Self.blob(center: center, radius: radius, time: time, wobble: 0.7 * travel, seed: 2.6)
                context.fill(ink, with: .color(.black))
                Self.drawRim(
                    &context, path: ink, center: center, time: time, strength: 0.35 + 0.65 * travel,
                    colors: Self.inkColors
                )
            }
            return
        }

        // Smoothstep keeps the front on screen longer than a cubic would: the edge is the show.
        let opened = min(1, max(0, time / Self.coverTime))
        let progress = opened * opened * (3 - 2 * opened)
        guard progress < 1 else {
            context.fill(Path(bounds), with: .color(.black))
            Self.drawDust(&context, size: size, time: time - Self.coverTime)
            return
        }
        let center = CGPoint(x: origin.x * size.width, y: origin.y * size.height)
        let radius = 5 + progress * Self.reach(from: center, in: size) * 1.18
        let wobble = 1 - progress
        let ink = Self.blob(center: center, radius: radius, time: time, wobble: wobble, seed: 0.8)
        context.fill(ink, with: .color(.black))

        let strength = pow(wobble, 0.7)
        // Two faint pressure waves run ahead of the ink.
        for wave in 1...2 {
            let ring = Path(ellipseIn: CGRect(
                x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius
            ).insetBy(dx: -CGFloat(wave) * 46 * (0.4 + progress), dy: -CGFloat(wave) * 46 * (0.4 + progress)))
            context.stroke(ring, with: .color(.white.opacity(0.14 * strength / Double(wave))), lineWidth: 1)
        }
        Self.drawRim(&context, path: ink, center: center, time: time, strength: strength, colors: Self.inkColors)
        Self.drawSparks(
            &context, center: center, radius: radius, time: time, strength: strength, bounds: bounds,
            colors: [CleaningPalette.violet, CleaningPalette.glow, .white]
        )
    }

    private static let inkColors = [
        CleaningPalette.violet, CleaningPalette.glow, .white, CleaningPalette.violet, CleaningPalette.mint,
        CleaningPalette.violet,
    ]

    private static func easeInOut(_ value: Double) -> Double {
        let x = min(1, max(0, value))
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    /// Distance from `center` to the farthest corner.
    private static func reach(from center: CGPoint, in size: CGSize) -> CGFloat {
        hypot(max(center.x, size.width - center.x), max(center.y, size.height - center.y))
    }

    /// A circle whose edge ripples and throws out a few fingers, like ink spreading in water.
    private static func blob(center: CGPoint, radius: CGFloat, time: Double, wobble: Double, seed: Double) -> Path {
        let count = 96
        let points = (0..<count).map { index -> CGPoint in
            let angle = Double(index) / Double(count) * 2 * .pi
            let wave = 0.5 * sin(3 * angle + 2.1 * time + seed)
                + 0.3 * sin(5 * angle - 3.3 * time + 1.7)
                + 0.2 * sin(8 * angle + 4.7 * time + 0.6)
            let finger = pow(max(0, sin(6 * angle + 1.3 * time + seed * 2)), 8)
            let distance = radius * (1 + wobble * (0.1 * wave + 0.2 * finger))
            return CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
        }
        func middle(_ first: CGPoint, _ second: CGPoint) -> CGPoint {
            CGPoint(x: (first.x + second.x) / 2, y: (first.y + second.y) / 2)
        }
        var path = Path()
        path.move(to: middle(points[count - 1], points[0]))
        for index in 0..<count {
            path.addQuadCurve(to: middle(points[index], points[(index + 1) % count]), control: points[index])
        }
        path.closeSubpath()
        return path
    }

    /// Light on the moving edge: a wide soft halo under a thin bright line, both in a slowly turning gradient.
    private static func drawRim(
        _ context: inout GraphicsContext, path: Path, center: CGPoint, time: Double, strength: Double, colors: [Color]
    ) {
        guard strength > 0.01 else { return }
        let shading = GraphicsContext.Shading.conicGradient(
            Gradient(colors: colors), center: center, angle: .radians(time * 1.7)
        )
        var halo = context
        halo.blendMode = .plusLighter
        halo.opacity = strength
        halo.addFilter(.blur(radius: 18))
        halo.stroke(path, with: shading, lineWidth: 30)
        var line = context
        line.blendMode = .plusLighter
        line.opacity = strength
        line.stroke(path, with: shading, lineWidth: 3)
    }

    /// Short streaks thrown ahead of the front.
    private static func drawSparks(
        _ context: inout GraphicsContext, center: CGPoint, radius: CGFloat, time: Double, strength: Double,
        bounds: CGRect, colors: [Color]
    ) {
        guard strength > 0.01, radius > 2 else { return }
        var light = context
        light.blendMode = .plusLighter
        let visible = bounds.insetBy(dx: -40, dy: -40)
        for index in 0..<130 {
            let a = cleaningNoise(index, 1), b = cleaningNoise(index, 2), c = cleaningNoise(index, 3)
            let angle = a * 2 * .pi + 0.15 * sin(time * 2 + c * 9)
            let distance = radius * (1.01 + 0.2 * b) + 10 * sin(time * 7 + c * 20)
            let direction = CGPoint(x: cos(angle), y: sin(angle))
            let head = CGPoint(x: center.x + direction.x * distance, y: center.y + direction.y * distance)
            guard visible.contains(head) else { continue }
            let tail = 8 + 30 * c
            var streak = Path()
            streak.move(to: head)
            streak.addLine(to: CGPoint(x: head.x - direction.x * tail, y: head.y - direction.y * tail))
            let twinkle = 0.45 + 0.55 * abs(sin(time * (5 + 9 * a) + b * 6))
            light.stroke(
                streak, with: .color(colors[index % colors.count].opacity(strength * twinkle)),
                style: StrokeStyle(lineWidth: 1 + 1.6 * b, lineCap: .round)
            )
        }
    }

    /// What the wave leaves behind: motes that glint for a moment, drift up and go out.
    private static func drawDust(_ context: inout GraphicsContext, size: CGSize, time: Double) {
        let envelope = min(1, time / 0.25) * max(0, 1 - time / dustTime)
        guard envelope > 0 else { return }
        for index in 0..<80 {
            let a = cleaningNoise(index, 11), b = cleaningNoise(index, 12), c = cleaningNoise(index, 13)
            let x = a * size.width + 16 * sin(time * (0.5 + c) + b * 6)
            let y = b * size.height - time * (6 + 22 * c)
            let glint = pow(abs(sin(time * (1.2 + 2.6 * a) + c * 6)), 3)
            let side = 1 + 1.8 * c
            context.fill(
                Path(ellipseIn: CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side)),
                with: .color(.white.opacity(envelope * (0.12 + 0.6 * glint)))
            )
        }
    }

    // MARK: Content

    private var content: some View {
        VStack(spacing: 26) {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let seconds = remainingSeconds
                let fraction = remainingFraction
                let urgent = seconds <= 5
                let isStill = reduceMotion
                // The ticks, the track, the arc and its head share one circle, so the head's radius comes from the
                // same number as their size.
                let diameter: CGFloat = 340
                ZStack {
                    ZStack {
                        Circle()
                            .stroke(.white.opacity(0.14), style: StrokeStyle(lineWidth: 6, dash: [1.5, 16.302]))
                        Circle().stroke(.white.opacity(0.07), lineWidth: 5)
                        Circle()
                            .trim(from: 0, to: fraction)
                            .stroke(
                                AngularGradient(
                                    colors: urgent
                                        ? [CleaningPalette.warm, CleaningPalette.hot, CleaningPalette.warm]
                                        : [CleaningPalette.glow, CleaningPalette.violet, CleaningPalette.glow],
                                    center: .center
                                ),
                                style: StrokeStyle(lineWidth: 5, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .shadow(color: (urgent ? CleaningPalette.hot : CleaningPalette.violet).opacity(0.6), radius: 10)
                        // A bright head rides the end of the arc.
                        Circle()
                            .fill(.white)
                            .frame(width: 9, height: 9)
                            .shadow(color: urgent ? CleaningPalette.warm : CleaningPalette.glow, radius: 6)
                            .shadow(color: urgent ? CleaningPalette.hot : CleaningPalette.violet, radius: 14)
                            .offset(y: -diameter / 2)
                            .rotationEffect(.degrees(360 * fraction))
                            .opacity(fraction > 0.002 ? 1 : 0)
                    }
                    .frame(width: diameter, height: diameter)
                    .animation(.linear(duration: 0.25), value: fraction)
                    .scaleEffect(showsRing ? 1 : 0.5)
                    .rotationEffect(.degrees(showsRing || reduceMotion ? 0 : -140))
                    .opacity(showsRing ? 1 : 0)

                    VStack(spacing: 4) {
                        Text("Keyboard Cleaning")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.white.opacity(0.55))
                        Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                            .font(.system(size: 78, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(urgent ? CleaningPalette.warm : .white)
                            .contentTransition(.numericText(countsDown: true))
                            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: seconds)
                            // The last seconds tick visibly.
                            .keyframeAnimator(initialValue: 1.0, trigger: urgent ? seconds : -1) { view, scale in
                                view.scaleEffect(isStill ? 1 : scale)
                            } keyframes: { _ in
                                KeyframeTrack {
                                    SpringKeyframe(1.12, duration: 0.14, spring: .snappy)
                                    SpringKeyframe(1.0, duration: 0.5, spring: .bouncy)
                                }
                            }
                            .accessibilityLabel("Time remaining")
                            .accessibilityValue(Text("\(seconds) seconds"))
                    }
                    .scaleEffect(showsTimer ? 1 : 0.7)
                    .blur(radius: showsTimer || reduceMotion ? 0 : 8)
                    .opacity(showsTimer ? 1 : 0)
                }
                .frame(width: 344, height: 344)
            }

            UnlockRow(progress: model.progress, isShown: showsKeys)
                .onGeometryChange(for: CGPoint.self) { proxy in
                    let frame = proxy.frame(in: .named(Self.space))
                    return CGPoint(x: frame.midX, y: frame.midY)
                } action: { center in
                    keyRowCenter = center
                }
                .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text("Type **unlock** and press **Return** to finish early.")
                HStack(spacing: 8) {
                    Text(feedback)
                        .foregroundStyle(model.progress.feedback == .ready ? CleaningPalette.mint : .white.opacity(0.7))
                        .contentTransition(.opacity)
                    if model.progress.feedback == .ready {
                        Image(systemName: "return")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(width: 30, height: 22)
                            .background(CleaningPalette.mint, in: .rect(cornerRadius: 6))
                            .shadow(color: CleaningPalette.mint.opacity(0.7), radius: 8)
                            .phaseAnimator([1.0, 1.16]) { view, scale in
                                view.scaleEffect(reduceMotion ? 1 : scale)
                            } animation: { _ in
                                .easeInOut(duration: 0.55)
                            }
                            .transition(.scale.combined(with: .opacity))
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 24)
                .animation(.snappy(duration: 0.25), value: model.progress.feedback)
            }
            .font(.callout)
            .foregroundStyle(.white.opacity(0.7))
            .opacity(showsHint ? 1 : 0)
            .offset(y: showsHint || reduceMotion ? 0 : 8)
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
    }

    // MARK: Phases

    private func open() {
        isStill = reduceMotion
        guard !isStill else {
            withAnimation(.easeOut(duration: 0.3)) {
                cover = 1
                showsRing = true
                showsTimer = true
                showsKeys = true
                showsHint = true
            }
            return
        }
        openedAt = .now
        withAnimation(.easeOut(duration: 0.45)) { frost = 1 }
        Task {
            // The countdown assembles piece by piece once the ink has passed the middle of the screen.
            try? await Task.sleep(for: .seconds(Self.coverTime * 0.62))
            withAnimation(.spring(duration: 0.85, bounce: 0.28)) { showsRing = true }
            try? await Task.sleep(for: .milliseconds(220))
            withAnimation(.spring(duration: 0.6, bounce: 0.3)) { showsTimer = true }
            try? await Task.sleep(for: .milliseconds(180))
            showsKeys = true
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.easeOut(duration: 0.45)) { showsHint = true }
            try? await Task.sleep(for: .seconds(Self.coverTime * 0.38 + Self.dustTime))
            if model.ending == nil { isSettled = true }
        }
    }

    private func close(_ ending: CleaningScreenModel.Ending) {
        guard !isStill else {
            withAnimation(.easeIn(duration: 0.3)) {
                cover = 0
                leaves = true
            }
            return
        }
        if openedAt == nil { openedAt = .now }
        frost = 1
        isSettled = false
        endedAt = .now
        withAnimation(.easeIn(duration: ending == .unlocked ? 0.38 : 0.22)) { leaves = true }
        // The desktop comes back out of focus and sharpens last. The frost layer has just been put back, so it
        // must first appear at full strength: a change in this same update would insert it already cleared.
        Task {
            try? await Task.sleep(for: .milliseconds(ending == .unlocked ? 450 : 200))
            withAnimation(.easeInOut(duration: 0.5)) { frost = 0 }
        }
    }

    private var remainingSeconds: Int {
        let remaining = ContinuousClock.now.duration(to: model.deadline).components
        guard remaining.seconds >= 0 else { return 0 }
        return Int(remaining.seconds) + (remaining.attoseconds > 0 ? 1 : 0)
    }

    private var remainingFraction: Double {
        let remaining = ContinuousClock.now.duration(to: model.deadline) / model.duration
        return min(1, max(0, remaining))
    }

    private var feedback: LocalizedStringKey {
        switch model.progress.feedback {
        case .none: ""
        case .incorrectLetter: "Try again: unlock."
        case .incomplete: "Enter all six letters before pressing Return."
        case .ready: "Press Return to finish."
        }
    }
}

/// Blur of whatever is behind the cover window, so the desktop goes out of focus as the ink arrives.
private struct Frost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .fullScreenUI
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

// MARK: - Unlock keys

/// The six keys of the unlock command. Each accepted letter presses its key and throws sparks; a wrong one
/// shakes the row and drains it; the full word turns the row green and waves it.
struct UnlockRow: View {
    let progress: CleaningUnlockProgress
    let isShown: Bool

    @State private var shakes = 0.0
    @State private var wave = 0
    @State private var bursts: [Burst] = []
    @State private var serial = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let keyWidth: CGFloat = 46
    static let keyHeight: CGFloat = 50
    static let spacing: CGFloat = 9
    private static let count = CleaningUnlockProgress.command.count
    static let rowWidth = CGFloat(count) * keyWidth + CGFloat(count - 1) * spacing
    private static let burstLife = 0.95

    struct Burst: Identifiable {
        enum Kind {
            case hit, ready, miss
        }

        let id: Int
        let index: Int
        let start: Date
        let kind: Kind
    }

    var body: some View {
        let ready = progress.matched == Self.count
        VStack(spacing: 14) {
            HStack(spacing: Self.spacing) {
                ForEach(0..<Self.count, id: \.self) { index in
                    UnlockKey(
                        letter: CleaningUnlockProgress.command[index], index: index,
                        isLit: index < progress.matched, isReady: ready, wave: wave
                    )
                    .offset(y: isShown || reduceMotion ? 0 : -34)
                    .scaleEffect(isShown || reduceMotion ? 1 : 0.6)
                    .opacity(isShown ? 1 : 0)
                    .animation(
                        reduceMotion
                            ? .easeOut(duration: 0.2)
                            : .spring(duration: 0.55, bounce: 0.5).delay(Double(index) * 0.06),
                        value: isShown
                    )
                }
            }
            .modifier(Shake(travel: shakes))
            .keyframeAnimator(initialValue: 0.0, trigger: progress.mistakes) { view, flash in
                view
                    .colorMultiply(Color(red: 1, green: 1 - 0.55 * flash, blue: 1 - 0.55 * flash))
                    .shadow(color: CleaningPalette.miss.opacity(0.8 * flash), radius: 14)
            } keyframes: { _ in
                KeyframeTrack {
                    LinearKeyframe(1.0, duration: 0.06)
                    LinearKeyframe(0.0, duration: 0.5)
                }
            }
            .overlay { sparks }

            // The word fills in under the keys.
            Capsule()
                .fill(.white.opacity(0.08))
                .frame(width: Self.rowWidth, height: 3)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(
                            colors: ready
                                ? [CleaningPalette.mint, CleaningPalette.glow]
                                : [CleaningPalette.glow, CleaningPalette.violet],
                            startPoint: .leading, endPoint: .trailing
                        ))
                        .frame(width: Self.rowWidth * CGFloat(progress.matched) / CGFloat(Self.count))
                        .shadow(color: (ready ? CleaningPalette.mint : CleaningPalette.violet).opacity(0.9), radius: 6)
                }
                .opacity(isShown ? 1 : 0)
                .animation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.3), value: progress.matched)
                .animation(.easeOut(duration: 0.3).delay(0.4), value: isShown)
        }
        .onChange(of: progress) { old, new in
            guard !reduceMotion else { return }
            if new.mistakes != old.mistakes {
                withAnimation(.linear(duration: 0.4)) { shakes += 1 }
                emit(.miss, at: 0..<max(1, old.matched))
            } else if new.matched > old.matched {
                if new.matched == Self.count {
                    emit(.ready, at: 0..<Self.count)
                    wave += 1
                } else {
                    emit(.hit, at: (new.matched - 1)..<new.matched)
                }
            }
        }
    }

    private var sparks: some View {
        // The timeline only runs while something is in the air.
        TimelineView(.animation(paused: bursts.isEmpty)) { timeline in
            Canvas { context, size in
                for burst in bursts {
                    Self.draw(burst, in: &context, size: size, now: timeline.date)
                }
            }
        }
        .frame(width: Self.rowWidth + 280, height: Self.keyHeight + 280)
        .allowsHitTesting(false)
    }

    private func emit(_ kind: Burst.Kind, at indices: Range<Int>) {
        let now = Date.now
        bursts.removeAll { now.timeIntervalSince($0.start) > Self.burstLife }
        for index in indices {
            serial += 1
            bursts.append(Burst(id: serial, index: index, start: now, kind: kind))
        }
        let last = serial
        Task {
            try? await Task.sleep(for: .seconds(Self.burstLife + 0.05))
            if serial == last { bursts.removeAll() }
        }
    }

    static func draw(_ burst: Burst, in context: inout GraphicsContext, size: CGSize, now: Date) {
        let time = now.timeIntervalSince(burst.start)
        guard time >= 0, time < burstLife else { return }
        let center = CGPoint(
            x: size.width / 2 + (CGFloat(burst.index) - CGFloat(count - 1) / 2) * (keyWidth + spacing),
            y: size.height / 2
        )
        let palette: [Color] = switch burst.kind {
        case .hit: [CleaningPalette.violet, CleaningPalette.glow, .white]
        case .ready: [CleaningPalette.mint, .white, CleaningPalette.glow]
        case .miss: [CleaningPalette.miss, CleaningPalette.hot, CleaningPalette.warm]
        }
        var light = context
        light.blendMode = .plusLighter

        if burst.kind != .miss {
            // A ring the shape of the key spreads from it.
            let travel = min(1, time / 0.45)
            let grow = 1 + 0.95 * (1 - pow(1 - travel, 3))
            let ring = CGRect(
                x: center.x - keyWidth * grow / 2, y: center.y - keyHeight * grow / 2,
                width: keyWidth * grow, height: keyHeight * grow
            )
            light.stroke(
                Path(roundedRect: ring, cornerRadius: 12 * grow, style: .continuous),
                with: .color(palette[0].opacity(0.8 * (1 - travel))), lineWidth: 2
            )
        }

        let particles = burst.kind == .miss ? 7 : 16
        for particle in 0..<particles {
            let salt = burst.id * 31 + particle
            let a = cleaningNoise(salt, 1), b = cleaningNoise(salt, 2), c = cleaningNoise(salt, 3)
            let life = 0.5 + 0.4 * c
            guard time < life else { continue }
            let angle: Double = switch burst.kind {
            case .hit: -.pi / 2 + (a - 0.5) * 2.6
            case .ready: a * 2 * .pi
            case .miss: .pi / 2 + (a - 0.5) * 1.2
            }
            let speed = burst.kind == .miss ? 30 + 70 * b : 90 + 190 * b
            func position(_ moment: Double) -> CGPoint {
                CGPoint(
                    x: center.x + cos(angle) * speed * moment,
                    y: center.y + sin(angle) * speed * moment + 150 * moment * moment
                )
            }
            var streak = Path()
            streak.move(to: position(max(0, time - 0.035)))
            streak.addLine(to: position(time))
            light.stroke(
                streak, with: .color(palette[particle % palette.count].opacity(pow(1 - time / life, 1.5))),
                style: StrokeStyle(lineWidth: 1.4 + 1.8 * c, lineCap: .round)
            )
        }
    }
}

private struct UnlockKey: View {
    let letter: Character
    let index: Int
    let isLit: Bool
    let isReady: Bool
    let wave: Int

    @State private var presses = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Pose {
        var scale = 1.0
        var lift = 0.0
        var flash = 0.0
    }

    var body: some View {
        let tint = isReady ? CleaningPalette.mint : CleaningPalette.violet
        Text(verbatim: String(letter))
            .font(.system(.title2, design: .rounded, weight: .semibold))
            .foregroundStyle(isLit ? (isReady ? Color.black.opacity(0.8) : Color.white) : Color(white: 0.6))
            .frame(width: UnlockRow.keyWidth, height: UnlockRow.keyHeight)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isLit
                        ? AnyShapeStyle(LinearGradient(
                            colors: isReady
                                ? [CleaningPalette.mint, CleaningPalette.glow]
                                : [CleaningPalette.violet, Color(red: 0.36, green: 0.26, blue: 0.74)],
                            startPoint: .top, endPoint: .bottom))
                        : AnyShapeStyle(Color(white: 0.12)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(isLit ? 0.4 : 0.1), lineWidth: 1)
            }
            .shadow(color: tint.opacity(isLit ? 0.75 : 0), radius: 13)
            .scaleEffect(isLit && !reduceMotion ? 1.06 : 1)
            .offset(y: isLit && !reduceMotion ? -3 : 0)
            // Lights go out from the right when the word is rejected.
            .animation(
                reduceMotion ? nil : .easeOut(duration: 0.22).delay(isLit ? 0 : Double(5 - index) * 0.035),
                value: isLit
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.3).delay(Double(index) * 0.05), value: isReady)
            .keyframeAnimator(initialValue: Pose(), trigger: presses) { view, pose in
                view
                    .scaleEffect(pose.scale)
                    .offset(y: pose.lift)
                    .brightness(pose.flash)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    CubicKeyframe(0.84, duration: 0.07)
                    SpringKeyframe(1.22, duration: 0.18, spring: .bouncy)
                    SpringKeyframe(1.0, duration: 0.4, spring: .bouncy)
                }
                KeyframeTrack(\.lift) {
                    CubicKeyframe(3, duration: 0.07)
                    SpringKeyframe(-12, duration: 0.18, spring: .snappy)
                    SpringKeyframe(0, duration: 0.45, spring: .bouncy)
                }
                KeyframeTrack(\.flash) {
                    LinearKeyframe(0.45, duration: 0.08)
                    LinearKeyframe(0, duration: 0.4)
                }
            }
            .onChange(of: isLit) { _, lit in
                if lit, !reduceMotion { presses += 1 }
            }
            .onChange(of: wave) { _, _ in
                guard !reduceMotion else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(120 + 60 * index))
                    presses += 1
                }
            }
    }
}

/// Horizontal "no" shake; each whole unit of `travel` is one shake.
private struct Shake: GeometryEffect {
    var travel: Double

    var animatableData: Double {
        get { travel }
        set { travel = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 9 * sin(travel * .pi * 6) * abs(sin(travel * .pi)), y: 0))
    }
}
