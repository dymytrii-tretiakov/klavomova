import KeySwitchCore
import SwiftUI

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
    private let message: String?
    private let scrolls: Bool
    private let perform: (LayoutSettingsControl) -> Void

    public init(
        access: InputAccess, exceptions: [LayoutException], shortcut: String, isRecording: Bool,
        isPaused: Bool, isAutomaticReplacementEnabled: Bool = false, selected: LayoutSettingsControl, message: String?,
        profiles: [LayoutApplicationProfile] = [], importMessage: String? = nil,
        scrolls: Bool = true, perform: @escaping (LayoutSettingsControl) -> Void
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
        self.message = message
        self.scrolls = scrolls
        self.perform = perform
    }

    public var body: some View {
        if scrolls {
            ScrollViewReader { proxy in
                ScrollView { sections.padding(18) }
                    .onChange(of: selected) { _, control in proxy.scrollTo(control, anchor: nil) }
            }
            .frame(minWidth: 375, minHeight: 410)
        } else {
            sections
        }
    }

    private var sections: some View {
        GlassEffectContainer(spacing: 6) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Settings").font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("System permissions").font(.callout).foregroundStyle(.secondary)
                }
                section("Permissions") {
                    permission("Input Monitoring", description: "Monitor keyboard events",
                               granted: access.canMonitorInput, action: .inputMonitoring)
                    permission("Accessibility", description: "Manage text input in apps",
                               granted: access.canUseAccessibility, action: .accessibility)
                    control(.refreshAccess) { Text("Refresh permissions") }
                }
                Text("Permission status is managed by macOS.")
                    .font(.callout).foregroundStyle(.secondary)
                section("Keyboard") {
                    control(.recordHotKey) {
                        Text("Actions shortcut")
                        Spacer()
                        if isRecording {
                            Text("Press a shortcut…")
                        } else {
                            Text(verbatim: shortcut).monospacedDigit()
                        }
                    }
                    if let message {
                        Text(verbatim: message)
                            .font(.caption)
                            .padding(.horizontal, 8)
                    } else if isRecording {
                        Text("Press Esc to cancel.")
                            .font(.caption)
                            .padding(.horizontal, 8)
                    }
                    control(.togglePause) {
                        Text(isPaused ? "Resume correction" : "Pause correction")
                    }
                    automaticReplacementToggle
                }
                section("Application profiles") {
                    control(.addApplicationProfile) {
                        Label("Add Application…", systemImage: "plus")
                    }
                    ForEach(profiles) { profile in
                        control(.editApplicationProfile(profile.id)) {
                            Text(verbatim: profile.name).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(modeLabel(profile.mode)).fixedSize()
                            Image(systemName: "chevron.right").accessibilityHidden(true)
                        }
                    }
                }
                section("Layout exceptions") {
                    control(.importExceptions) {
                        Label("Import Terms…", systemImage: "square.and.arrow.down")
                    }
                    if let importMessage {
                        Text(verbatim: importMessage)
                            .font(.callout)
                            .padding(.horizontal, 8)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if exceptions.isEmpty {
                        Text("No saved exceptions").font(.callout).padding(.horizontal, 8)
                    } else {
                        ForEach(exceptions) { exception in
                            control(.removeException(exception)) {
                                Text(verbatim: exception.word).lineLimit(1)
                                Spacer()
                                Text(exception.language == .english ? "English" : "Ukrainian")
                                Image(systemName: "minus.circle").accessibilityHidden(true)
                            }
                            .accessibilityLabel(Text("Remove exception for \(exception.word)"))
                        }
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

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 8)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 17))
    }

    @ViewBuilder
    private func permission(
        _ label: LocalizedStringKey, description: LocalizedStringKey, granted: Bool, action: LayoutSettingsControl
    ) -> some View {
        let title = VStack(alignment: .leading, spacing: 3) {
            Text(label).fontWeight(.medium)
            Text(description).font(.caption)
        }
        if granted {
            HStack {
                title
                Spacer()
                Label("Granted", systemImage: "checkmark")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        } else {
            control(action) {
                title
                Spacer()
                Text("Request Access").padding(.vertical, 7)
            }
        }
    }

    private var automaticReplacementToggle: some View {
        let action = LayoutSettingsControl.toggleAutomaticReplacement
        return controlRow(action) {
            Toggle("Automatic Replacement", isOn: Binding(
                get: { isAutomaticReplacementEnabled },
                set: { if $0 != isAutomaticReplacementEnabled { perform(action) } }
            ))
            .toggleStyle(.switch)
        }
        .id(action)
    }

    private func control<Label: View>(
        _ action: LayoutSettingsControl, @ViewBuilder label: () -> Label
    ) -> some View {
        Button {
            perform(action)
        } label: {
            controlRow(action, label: label)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(action == selected ? .isSelected : [])
        .id(action)
    }

    private func controlRow<Label: View>(
        _ action: LayoutSettingsControl, @ViewBuilder label: () -> Label
    ) -> some View {
        HStack(content: label)
            .font(.callout)
            .frame(maxWidth: .infinity, minHeight: 27, alignment: .leading)
            .padding(.horizontal, 8)
            .background(action == selected ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(action == selected ? Color.accentColor : .clear, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(.rect(cornerRadius: 8))
    }
}
