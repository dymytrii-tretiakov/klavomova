import AppKit
import KeySwitchCore
import SwiftUI

/// Settings window content: grouped rows in the style of System Settings.
/// `selected` is the keyboard cursor the host moves with Tab; it is drawn only while the keyboard is in use.
public struct LayoutKeyboardSettingsView: View {
    private let access: InputAccess
    private let exceptions: [LayoutException]
    private let profiles: [LayoutApplicationProfile]
    private let importMessage: String?
    private let shortcut: String
    private let isRecording: Bool
    private let isPaused: Bool
    private let isAutomaticReplacementEnabled: Bool
    private let selected: LayoutSettingsControl
    private let showsKeyboardCursor: Bool
    private let message: String?
    private let version: String?
    private let perform: (LayoutSettingsControl) -> Void

    public init(
        access: InputAccess, exceptions: [LayoutException], shortcut: String, isRecording: Bool,
        isPaused: Bool, isAutomaticReplacementEnabled: Bool = false, selected: LayoutSettingsControl,
        showsKeyboardCursor: Bool = true, message: String?,
        profiles: [LayoutApplicationProfile] = [], importMessage: String? = nil, version: String? = nil,
        perform: @escaping (LayoutSettingsControl) -> Void
    ) {
        self.access = access
        self.exceptions = exceptions
        self.profiles = profiles
        self.importMessage = importMessage
        self.shortcut = shortcut
        self.isRecording = isRecording
        self.isPaused = isPaused
        self.isAutomaticReplacementEnabled = isAutomaticReplacementEnabled
        self.selected = selected
        self.showsKeyboardCursor = showsKeyboardCursor
        self.message = message
        self.version = version
        self.perform = perform
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    hero
                    permissions
                    correction
                    applications
                    terms
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: selected) { _, control in proxy.scrollTo(control, anchor: nil) }
        }
        .frame(minWidth: 420, minHeight: 420)
        .tint(KlavomovaStyle.accent)
    }

    private var hero: some View {
        HStack(spacing: 14) {
            BrandGlyph(size: 52)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text("Klavomova")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Fixes text typed in the wrong keyboard layout.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let version {
                    Text("Version \(version)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private var permissions: some View {
        group("Permissions", footer: "Permission status is managed by macOS.") {
            permission(
                "Input Monitoring", description: "Monitor keyboard events", symbol: "keyboard", tile: .indigo,
                granted: access.canMonitorInput, action: .inputMonitoring
            )
            rowDivider
            permission(
                "Accessibility", description: "Manage text input in apps", symbol: "accessibility", tile: .blue,
                granted: access.canUseAccessibility, action: .accessibility
            )
            rowDivider
            control(.refreshAccess) {
                Label("Refresh permissions", systemImage: "arrow.clockwise")
                    .foregroundStyle(KlavomovaStyle.accent)
            }
        }
    }

    private var correction: some View {
        group("Keyboard") {
            toggle(
                .togglePause, "Layout correction", description: "Suggest a fix when a word looks typed in the wrong layout.",
                isOn: !isPaused
            )
            rowDivider
            toggle(
                .toggleAutomaticReplacement, "Automatic Replacement",
                description: "Replace confident matches while you type.", isOn: isAutomaticReplacementEnabled
            )
            rowDivider
            control(.recordHotKey) {
                Text("Actions shortcut")
                Spacer(minLength: 8)
                if isRecording {
                    Text("Press a shortcut…")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(KlavomovaStyle.accent, in: .capsule)
                } else {
                    Keycap(title: shortcut)
                }
            }
            if let message {
                note(Text(verbatim: message), tint: .orange)
            } else if isRecording {
                note(Text("Press Esc to cancel."), tint: .secondary)
            }
        }
    }

    private var applications: some View {
        group("Application profiles") {
            ForEach(profiles) { profile in
                control(.editApplicationProfile(profile.id)) {
                    ApplicationIcon(bundleIdentifier: profile.id)
                    Text(verbatim: profile.name).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(modeLabel(profile.mode))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                rowDivider
            }
            control(.addApplicationProfile) {
                Label("Add Application…", systemImage: "plus")
                    .foregroundStyle(KlavomovaStyle.accent)
            }
        }
    }

    private var terms: some View {
        group("Layout exceptions") {
            control(.importExceptions) {
                Label("Import Terms…", systemImage: "square.and.arrow.down")
                    .foregroundStyle(KlavomovaStyle.accent)
            }
            if let importMessage {
                note(Text(verbatim: importMessage), tint: .secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            rowDivider
            if exceptions.isEmpty {
                Text("No saved exceptions")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    .padding(.horizontal, 8)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(exceptions) { exception in
                        control(.removeException(exception)) {
                            Text(verbatim: exception.word).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(exception.language == .english ? "English" : "Ukrainian")
                                .foregroundStyle(.secondary)
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .accessibilityLabel(Text("Remove exception for \(exception.word)"))
                        if exception != exceptions.last { rowDivider }
                    }
                }
            }
        }
    }

    private func modeLabel(_ mode: LayoutCorrectionMode) -> LocalizedStringKey {
        switch mode {
        case .automatic: "Automatic"
        case .suggestionsOnly: "Suggestions Only"
        case .disabled: "Off"
        }
    }

    private func group<Content: View>(
        _ title: LocalizedStringKey, footer: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 12)
            VStack(spacing: 0, content: content)
                .padding(4)
                .background(KlavomovaStyle.groupFill, in: .rect(cornerRadius: KlavomovaStyle.groupRadius + 2))
                .overlay {
                    RoundedRectangle(cornerRadius: KlavomovaStyle.groupRadius + 2, style: .continuous)
                        .strokeBorder(KlavomovaStyle.hairline, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
            }
        }
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(KlavomovaStyle.hairline)
            .frame(height: 1)
            .padding(.horizontal, 8)
    }

    private func note(_ text: Text, tint: Color) -> some View {
        text
            .font(.caption)
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
    }

    @ViewBuilder
    private func permission(
        _ label: LocalizedStringKey, description: LocalizedStringKey, symbol: String, tile: Color, granted: Bool,
        action: LayoutSettingsControl
    ) -> some View {
        let title = HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(tile.gradient, in: .rect(cornerRadius: 7))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
        }
        if granted {
            HStack {
                title
                Spacer(minLength: 8)
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .labelStyle(GrantedLabelStyle())
            }
            .frame(minHeight: 42)
            .padding(.horizontal, 8)
            .accessibilityElement(children: .combine)
        } else {
            control(action, minHeight: 42) {
                title
                Spacer(minLength: 8)
                Text("Request Access")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(KlavomovaStyle.accent, in: .capsule)
            }
        }
    }

    private func toggle(
        _ action: LayoutSettingsControl, _ title: LocalizedStringKey, description: LocalizedStringKey, isOn: Bool
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(isOn: Binding(get: { isOn }, set: { if $0 != isOn { perform(action) } })) {
                Text(title)
            }
            .toggleStyle(.switch)
            .labelsHidden()
        }
        .frame(minHeight: 42)
        .padding(.horizontal, 8)
        .keyboardCursor(showsKeyboardCursor && action == selected)
        .id(action)
    }

    private func control<Label: View>(
        _ action: LayoutSettingsControl, minHeight: CGFloat = 34, @ViewBuilder label: () -> Label
    ) -> some View {
        Button {
            perform(action)
        } label: {
            HStack(spacing: 10, content: label)
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
                .padding(.horizontal, 8)
        }
        .buttonStyle(SettingsRowStyle())
        .keyboardCursor(showsKeyboardCursor && action == selected)
        .accessibilityAddTraits(action == selected ? .isSelected : [])
        .id(action)
    }
}

private struct GrantedLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(.green)
            configuration.title.foregroundStyle(.secondary)
        }
    }
}

/// Row button: quiet at rest, tinted under the pointer like a list row.
private struct SettingsRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .background(
                    Color.primary.opacity(configuration.isPressed ? 0.12 : isHovered ? 0.06 : 0),
                    in: .rect(cornerRadius: KlavomovaStyle.rowRadius)
                )
                .contentShape(.rect(cornerRadius: KlavomovaStyle.rowRadius))
                .onHover { isHovered = $0 }
        }
    }
}

private struct ApplicationIcon: View {
    let bundleIdentifier: String

    var body: some View {
        Group {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            } else {
                Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}
