import KeySwitchCore
import SwiftUI

/// Passive hint next to the word: a glass capsule with the suggested spelling and the way to act on it.
public struct LayoutSuggestionView: View {
    private let candidate: LayoutCandidate
    private let shortcutTitle: String?
    private let openActions: () -> Void

    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(candidate: LayoutCandidate, shortcutTitle: String?, openActions: @escaping () -> Void) {
        self.candidate = candidate
        self.shortcutTitle = shortcutTitle
        self.openActions = openActions
    }

    public var body: some View {
        Button(action: openActions) {
            HStack(spacing: 8) {
                BrandGlyph(size: 20, isCircle: true)
                Text(verbatim: candidate.alternate)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let shortcutTitle {
                    Keycap(title: shortcutTitle)
                } else {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .frame(height: 32)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Actions for suggestion: \(candidate.alternate)"))
        .glassEffect(.regular.interactive(), in: .capsule)
        .frame(maxWidth: 300)
        .padding(KlavomovaStyle.glassMargin)
        .scaleEffect(isShown || reduceMotion ? 1 : 0.86, anchor: .bottom)
        .opacity(isShown ? 1 : 0)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.32, bounce: 0.36)) {
                isShown = true
            }
        }
    }
}

/// Keyboard-driven actions next to the caret. Looks and behaves like a system menu.
public struct LayoutKeyboardMenuView: View {
    private let menu: LayoutKeyboardMenu
    private let candidate: LayoutCandidate?
    private let isPaused: Bool
    private let topInset: CGFloat
    private let perform: (LayoutKeyboardAction) -> Void
    private let hover: (LayoutKeyboardAction) -> Void

    public init(
        menu: LayoutKeyboardMenu, candidate: LayoutCandidate?, isPaused: Bool, topInset: CGFloat = 0,
        perform: @escaping (LayoutKeyboardAction) -> Void, hover: @escaping (LayoutKeyboardAction) -> Void = { _ in }
    ) {
        self.menu = menu
        self.candidate = candidate
        self.isPaused = isPaused
        self.topInset = topInset
        self.perform = perform
        self.hover = hover
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            header
            ForEach(Array(menu.actions.enumerated()), id: \.element) { index, action in
                if index > 0, group(of: action) != group(of: menu.actions[index - 1]) {
                    Rectangle()
                        .fill(KlavomovaStyle.hairline)
                        .frame(height: 1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
                row(action)
            }
        }
        .padding(5)
        .padding(.top, topInset)
        .frame(width: 252)
        .glassEffect(.regular, in: .rect(cornerRadius: KlavomovaStyle.menuRadius))
    }

    @ViewBuilder private var header: some View {
        if let candidate {
            HStack(spacing: 6) {
                Text(verbatim: candidate.typed)
                    .strikethrough(color: .secondary)
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text(verbatim: candidate.alternate).fontWeight(.semibold)
            }
            .accessibilityElement(children: .combine)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.top, 5)
            .padding(.bottom, 6)
        } else {
            Text("Klavomova")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 8)
                .padding(.top, 5)
                .padding(.bottom, 4)
        }
    }

    private func row(_ action: LayoutKeyboardAction) -> some View {
        let selected = action == menu.selected
        return Button {
            perform(action)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol(for: action))
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
                Text(label(for: action)).lineLimit(1)
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "return")
                        .font(.caption.weight(.semibold))
                        .opacity(0.8)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(selected ? AnyShapeStyle(KlavomovaStyle.accent) : AnyShapeStyle(.clear),
                        in: .rect(cornerRadius: KlavomovaStyle.menuRadius - 5))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { if $0 { hover(action) } }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func group(of action: LayoutKeyboardAction) -> Int {
        switch action {
        case .replace, .keep, .remember: 0
        case .switchLayout, .correctSelection, .undoCorrection: 1
        case .cleaning, .resources: 2
        case .togglePause, .settings: 3
        }
    }

    private func symbol(for action: LayoutKeyboardAction) -> String {
        switch action {
        case .replace: "text.badge.checkmark"
        case .keep: "text.badge.xmark"
        case .remember: "bookmark"
        case .switchLayout: "globe"
        case .correctSelection: "character.cursor.ibeam"
        case .undoCorrection: "arrow.uturn.backward"
        case .cleaning: "sparkles"
        case .resources: "gauge.with.dots.needle.33percent"
        case .togglePause: isPaused ? "play.fill" : "pause.fill"
        case .settings: "gearshape"
        }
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
