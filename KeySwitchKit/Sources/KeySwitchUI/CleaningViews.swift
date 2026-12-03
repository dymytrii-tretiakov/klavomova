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
        VStack(alignment: .leading, spacing: 15) {
            Text("Cleaning temporarily disables the keyboard and trackpad. The dark screen makes dust easier to see.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Duration", selection: $selection) {
                ForEach(CleaningDuration.allCases) { option in
                    Text("\(option.rawValue) sec").tag(option)
                }
            }
            .pickerStyle(.segmented)
            .disabled(isStarting)
            if let message {
                Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Start Cleaning", action: start)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isStarting)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onMoveCommand { direction in
            switch direction {
            case .left: move(by: -1)
            case .right: move(by: 1)
            default: break
            }
        }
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
    public var progress = CleaningUnlockProgress()

    public init(deadline: ContinuousClock.Instant) {
        self.deadline = deadline
    }
}

public struct CleaningScreen: View {
    private let model: CleaningScreenModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: CleaningScreenModel) {
        self.model = model
    }

    public var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 16) {
                Text("Keyboard Cleaning").font(.title2.weight(.semibold))
                TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                    let seconds = remainingSeconds
                    Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                        .font(.system(size: 72, weight: .medium, design: .monospaced))
                        .accessibilityLabel("Time remaining")
                        .accessibilityValue(Text("\(seconds) seconds"))
                }
                HStack(spacing: 6) {
                    ForEach(CleaningUnlockProgress.command.indices, id: \.self) { index in
                        let matched = index < model.progress.matched
                        Text(verbatim: String(CleaningUnlockProgress.command[index]))
                            .font(.system(.title3, design: .monospaced, weight: .semibold))
                            .foregroundStyle(matched ? Color.white : Color(white: 0.64))
                            .frame(width: 32, height: 35)
                            .background(matched ? Color(hue: 0.73, saturation: 0.40, brightness: 0.44)
                                                : Color(white: 0.16), in: .rect(cornerRadius: 6))
                            .scaleEffect(matched && !reduceMotion ? 1.06 : 1)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.29, dampingFraction: 0.58),
                           value: model.progress.matched)
                .accessibilityHidden(true)
                Text("Type **unlock** and press **Return** to finish early.")
                    .font(.callout)
                    .foregroundStyle(Color(white: 0.79))
                Text(feedback)
                    .font(.callout)
                    .foregroundStyle(Color(white: 0.79))
                    .frame(minHeight: 18)
            }
            .foregroundStyle(.white)
            .accessibilityElement(children: .contain)
        }
        .ignoresSafeArea()
    }

    private var remainingSeconds: Int {
        let remaining = ContinuousClock.now.duration(to: model.deadline).components
        guard remaining.seconds >= 0 else { return 0 }
        return Int(remaining.seconds) + (remaining.attoseconds > 0 ? 1 : 0)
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
