import KeySwitchCore
import SwiftUI

public struct LayoutSuggestionView: View {
    private let candidate: LayoutCandidate
    private let shortcutTitle: String?
    private let openActions: () -> Void

    public init(candidate: LayoutCandidate, shortcutTitle: String?, openActions: @escaping () -> Void) {
        self.candidate = candidate
        self.shortcutTitle = shortcutTitle
        self.openActions = openActions
    }

    public var body: some View {
        Button(action: openActions) {
            HStack(spacing: 8) {
                Text(verbatim: "ї").fontWeight(.semibold).accessibilityHidden(true)
                Text(verbatim: candidate.alternate).fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: 4)
                if let shortcutTitle {
                    Text(verbatim: shortcutTitle)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .padding(4)
                        .background(.secondary.opacity(0.15), in: .rect(cornerRadius: 5))
                } else {
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Actions for suggestion: \(candidate.alternate)"))
        .glassEffect(.regular.tint(.purple.opacity(0.13)), in: .rect(cornerRadius: 12))
        .padding(4)
    }
}

public struct LayoutKeyboardMenuView: View {
    private let menu: LayoutKeyboardMenu
    private let candidate: LayoutCandidate?
    private let isPaused: Bool
    private let perform: (LayoutKeyboardAction) -> Void

    public init(
        menu: LayoutKeyboardMenu, candidate: LayoutCandidate?, isPaused: Bool,
        perform: @escaping (LayoutKeyboardAction) -> Void
    ) {
        self.menu = menu
        self.candidate = candidate
        self.isPaused = isPaused
        self.perform = perform
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let candidate {
                HStack(spacing: 8) {
                    Text(verbatim: candidate.typed).foregroundStyle(.secondary)
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                    Text(verbatim: candidate.alternate).fontWeight(.semibold)
                }
                .accessibilityElement(children: .combine)
                .font(.subheadline)
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.bottom, 3)
            } else {
                Text("Klavomova")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 7)
                    .padding(.bottom, 3)
            }
            ForEach(menu.actions) { action in
                let selected = action == menu.selected
                Button {
                    perform(action)
                } label: {
                    HStack {
                        Text(label(for: action))
                        Spacer()
                        if selected { Text(verbatim: "↵").accessibilityHidden(true) }
                    }
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(selected ? Color.purple.opacity(0.28) : .clear, in: .rect(cornerRadius: 5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(8)
        .glassEffect(.regular.tint(.purple.opacity(0.13)), in: .rect(cornerRadius: 12))
        .padding(4)
    }

    private func label(for action: LayoutKeyboardAction) -> LocalizedStringKey {
        switch action {
        case .replace: "Replace"
        case .keep: "Keep"
        case .remember: "Remember"
        case .switchLayout: "Switch EN ↔ UK"
        case .correctSelection: "Correct Selection"
        case .undoCorrection: "Undo Last Correction"
        case .cleaning: "Clean Keyboard…"
        case .resources: "Mac Resources"
        case .togglePause: isPaused ? "Resume correction" : "Pause correction"
        case .settings: "Settings"
        }
    }
}
