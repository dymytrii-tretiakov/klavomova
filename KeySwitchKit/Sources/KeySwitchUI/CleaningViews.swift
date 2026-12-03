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
                .background(KlavomovaStyle.brandGradient, in: .circle)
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
                .tint(KlavomovaStyle.accent)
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
                    .regular.tint(selected ? KlavomovaStyle.accent : nil).interactive(), in: .rect(cornerRadius: 16)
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
    public let deadline: ContinuousClock.Instant
    public let duration: Duration
    public var progress = CleaningUnlockProgress()
    /// Set when input is live again; the screens play their closing animation before the host removes them.
    public var isFinishing = false

    public static let closingTime: Duration = .milliseconds(620)

    public init(deadline: ContinuousClock.Instant, duration: Duration) {
        self.deadline = deadline
        self.duration = duration
    }
}

/// Full-screen cover. Black pours out of `origin`, the countdown settles in, and the cover irises shut on exit.
/// It stays pure black behind the dim controls because the dark surface is what makes dust visible.
public struct CleaningScreen: View {
    private let model: CleaningScreenModel
    private let origin: UnitPoint

    @State private var cover = 0.0
    @State private var isCovered = false
    @State private var showsContent = false
    @State private var shakes = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let violet = Color(red: 0.62, green: 0.50, blue: 1)
    private static let glow = Color(red: 0.45, green: 0.78, blue: 1)

    public init(model: CleaningScreenModel, origin: UnitPoint = .center) {
        self.model = model
        self.origin = origin
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                curtain(in: proxy.size)
                content
                    .opacity(showsContent ? 1 : 0)
                    .scaleEffect(showsContent || reduceMotion ? 1 : 0.9)
                    .blur(radius: showsContent || reduceMotion ? 0 : 10)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .onAppear(perform: open)
        .onChange(of: model.isFinishing) { _, finishing in
            if finishing { close() }
        }
        .onChange(of: model.progress) { _, progress in
            guard progress.feedback == .incorrectLetter, !reduceMotion else { return }
            withAnimation(.linear(duration: 0.4)) { shakes += 1 }
        }
    }

    @ViewBuilder
    private func curtain(in size: CGSize) -> some View {
        if reduceMotion {
            Color.black.opacity(cover)
        } else if isCovered {
            Color.black
        } else {
            let center = CGPoint(x: origin.x * size.width, y: origin.y * size.height)
            // Far enough to reach the corner opposite the origin.
            let radius = hypot(max(center.x, size.width - center.x), max(center.y, size.height - center.y)) + 60
            ZStack {
                Circle()
                    .fill(.black)
                    .frame(width: 2 * radius, height: 2 * radius)
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [Self.violet, Self.glow, .white, Self.violet, Self.glow, Self.violet],
                            center: .center
                        ),
                        lineWidth: 26
                    )
                    .frame(width: 2 * radius + 26, height: 2 * radius + 26)
                    .blur(radius: 18)
                    .blendMode(.plusLighter)
                    .opacity(1 - cover * cover)
            }
            .position(center)
            .scaleEffect(max(0.0001, cover), anchor: origin)
        }
    }

    private var content: some View {
        VStack(spacing: 30) {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let seconds = remainingSeconds
                ZStack {
                    Circle().stroke(.white.opacity(0.07), lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: remainingFraction)
                        .stroke(
                            AngularGradient(colors: [Self.glow, Self.violet, Self.glow], center: .center),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .shadow(color: Self.violet.opacity(0.55), radius: 9)
                        .animation(.linear(duration: 0.25), value: remainingFraction)
                    VStack(spacing: 4) {
                        Text("Keyboard Cleaning")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.white.opacity(0.55))
                        Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                            .font(.system(size: 78, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: seconds)
                            .accessibilityLabel("Time remaining")
                            .accessibilityValue(Text("\(seconds) seconds"))
                    }
                }
                .frame(width: 310, height: 310)
            }

            HStack(spacing: 8) {
                ForEach(CleaningUnlockProgress.command.indices, id: \.self) { index in
                    keycap(CleaningUnlockProgress.command[index], matched: index < model.progress.matched)
                }
            }
            .modifier(Shake(travel: shakes))
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.55),
                       value: model.progress.matched)
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Type **unlock** and press **Return** to finish early.")
                Text(feedback)
                    .foregroundStyle(model.progress.feedback == .ready ? Self.glow : .white.opacity(0.7))
                    .frame(minHeight: 18)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.2), value: model.progress.feedback)
            }
            .font(.callout)
            .foregroundStyle(.white.opacity(0.7))
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
    }

    private func keycap(_ letter: Character, matched: Bool) -> some View {
        Text(verbatim: String(letter))
            .font(.system(.title2, design: .rounded, weight: .semibold))
            .foregroundStyle(matched ? Color.white : Color(white: 0.6))
            .frame(width: 42, height: 46)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(matched
                        ? AnyShapeStyle(LinearGradient(
                            colors: [Self.violet, Color(red: 0.36, green: 0.26, blue: 0.74)],
                            startPoint: .top, endPoint: .bottom))
                        : AnyShapeStyle(Color(white: 0.12)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(.white.opacity(matched ? 0.35 : 0.1), lineWidth: 1)
            }
            .shadow(color: Self.violet.opacity(matched ? 0.7 : 0), radius: 12)
            .scaleEffect(matched && !reduceMotion ? 1.08 : 1)
            .offset(y: matched && !reduceMotion ? -3 : 0)
    }

    private func open() {
        guard !reduceMotion else {
            withAnimation(.easeOut(duration: 0.3)) {
                cover = 1
                showsContent = true
            }
            return
        }
        withAnimation(.timingCurve(0.65, 0, 0.2, 1, duration: 0.95)) {
            cover = 1
        } completion: {
            // Swap the scaled circle for a flat fill so nothing can show through once the screen is covered.
            if !model.isFinishing { isCovered = true }
        }
        withAnimation(.spring(duration: 0.7, bounce: 0.22).delay(0.5)) { showsContent = true }
    }

    private func close() {
        guard !reduceMotion else {
            withAnimation(.easeIn(duration: 0.3)) {
                cover = 0
                showsContent = false
            }
            return
        }
        isCovered = false
        withAnimation(.easeIn(duration: 0.2)) { showsContent = false }
        withAnimation(.timingCurve(0.6, 0, 0.9, 0.4, duration: 0.5).delay(0.08)) { cover = 0 }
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
