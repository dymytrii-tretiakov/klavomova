import KeySwitchCore
import SwiftUI

/// Root page of the menu bar panel. It reads like a system menu: one highlight shared by pointer and keyboard.
public struct StatusMenuView: View {
    private let menu: StatusMenu
    private let access: InputAccess
    private let language: LayoutLanguage?
    private let layoutError: String?
    private let isPaused: Bool
    private let shortcut: String?
    private let resources: Set<ResourceIndicator>
    private let sample: SystemResourceSnapshot?
    private let seasonalEffects: Set<SeasonalEffect>
    private let isPreviewingSeason: Bool
    private let perform: (StatusMenuItem) -> Void
    private let hover: (StatusMenuItem, Bool) -> Void

    public init(
        menu: StatusMenu, access: InputAccess, language: LayoutLanguage?, layoutError: String?, isPaused: Bool,
        shortcut: String?, resources: Set<ResourceIndicator>, sample: SystemResourceSnapshot?,
        seasonalEffects: Set<SeasonalEffect> = [], isPreviewingSeason: Bool = false,
        perform: @escaping (StatusMenuItem) -> Void, hover: @escaping (StatusMenuItem, Bool) -> Void
    ) {
        self.menu = menu
        self.access = access
        self.language = language
        self.layoutError = layoutError
        self.isPaused = isPaused
        self.shortcut = shortcut
        self.resources = resources
        self.sample = sample
        self.seasonalEffects = seasonalEffects
        self.isPreviewingSeason = isPreviewingSeason
        self.perform = perform
        self.hover = hover
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if access.isReady {
                separator
                sectionTitle("Active layout")
                layoutRow(.english, code: "EN", name: "English")
                layoutRow(.ukrainian, code: "УК", name: "Українська")
                if let layoutError {
                    Text(verbatim: layoutError)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                }
            } else {
                accessCard
            }
            separator
            iconRow(.actions, "Actions", symbol: "command") {
                if let shortcut { Keycap(title: shortcut) }
            }
            iconRow(.cleaning, "Clean Keyboard…", symbol: "sparkles") { EmptyView() }
            iconRow(.resources, "Mac Resources", symbol: "gauge.with.dots.needle.33percent") {
                HStack(spacing: 5) {
                    ForEach(ResourceIndicator.allCases.filter(resources.contains)) { indicator in
                        ResourceRing(fraction: indicator.fraction(in: sample), color: indicator.color, lineWidth: 2.5)
                            .frame(width: 14, height: 14)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .accessibilityHidden(true)
            }
            if menu.items.contains(.seasonPreview) || menu.items.contains(.seasonal(.garland)) {
                separator
                sectionTitle("Seasonal effects")
                if menu.items.contains(.seasonPreview) {
                    switchRow(.seasonPreview, "Preview Out of Season", symbol: "calendar", isOn: isPreviewingSeason)
                }
                if menu.items.contains(.seasonal(.garland)) {
                    switchRow(.seasonal(.garland), "Garland", symbol: "lightbulb.max", isOn: seasonalEffects.contains(.garland))
                    switchRow(.seasonal(.snow), "Snow", symbol: "snowflake", isOn: seasonalEffects.contains(.snow))
                }
            }
            separator
            iconRow(.settings, "Settings…", symbol: "gearshape") { Keycap(title: "⌘,") }
            iconRow(.quit, "Quit LayoutFlip", symbol: "power") { Keycap(title: "⌘Q") }
        }
        .padding(6)
        .animation(.snappy(duration: 0.22), value: language)
        .animation(.snappy(duration: 0.22), value: menu.items)
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("LayoutFlip")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Group {
                    if !access.isReady {
                        Text("Access required").foregroundStyle(.orange)
                    } else if isPaused {
                        Text("Correction paused").foregroundStyle(.secondary)
                    } else {
                        Text("Correction is on").foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
            }
            Spacer(minLength: 8)
            if access.isReady {
                Toggle(isOn: Binding(
                    get: { !isPaused },
                    set: { if $0 == isPaused { perform(.toggleCorrection) } }
                )) {
                    Text("Layout correction")
                }
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(LayoutFlipStyle.accent)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(menu.selected == .toggleCorrection ? LayoutFlipStyle.hoverFill : .clear,
                    in: .rect(cornerRadius: LayoutFlipStyle.rowRadius))
        .id(StatusMenuItem.toggleCorrection)
    }

    private var accessCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Allow LayoutFlip to read keyboard input and interact with other apps.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                accessStatus("Input Monitoring", granted: access.canMonitorInput)
                accessStatus("Accessibility", granted: access.canUseAccessibility)
            }
            Button {
                perform(.setUpAccess)
            } label: {
                Text("Set Up Access")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .tint(LayoutFlipStyle.accent)
            .keyboardCursor(menu.selected == .setUpAccess, radius: 16)
            .id(StatusMenuItem.setUpAccess)
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 16))
        .padding(.horizontal, 2)
        .padding(.top, 4)
    }

    private func accessStatus(_ title: LocalizedStringKey, granted: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? Color.green : Color.orange)
                .accessibilityHidden(true)
            Text(title)
            Spacer()
            Text(granted ? "Granted" : "Required").foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private var separator: some View {
        Rectangle()
            .fill(LayoutFlipStyle.hairline)
            .frame(height: 1)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 2)
            .padding(.bottom, 3)
            .accessibilityAddTraits(.isHeader)
    }

    private func layoutRow(_ layout: LayoutLanguage, code: String, name: LocalizedStringKey) -> some View {
        let active = language == layout
        return row(.layout(layout)) {
            LanguageBadge(code: code, isActive: active)
        } title: {
            Text(name)
        } trailing: {
            if active {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(LayoutFlipStyle.accent)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func iconRow<Trailing: View>(
        _ item: StatusMenuItem, _ title: LocalizedStringKey, symbol: String, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        row(item, leading: { icon(symbol) }, title: { Text(title) }, trailing: trailing)
    }

    private func switchRow(
        _ item: StatusMenuItem, _ title: LocalizedStringKey, symbol: String, isOn: Bool
    ) -> some View {
        row(item) {
            icon(symbol)
        } title: {
            Text(title)
        } trailing: {
            // The row performs the change, so the switch only shows the state.
            Toggle(isOn: .constant(isOn)) { EmptyView() }
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .tint(LayoutFlipStyle.accent)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityValue(isOn ? Text("On") : Text("Off"))
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .frame(width: 28, height: 28)
            .background(Color.primary.opacity(0.08), in: .circle)
            .accessibilityHidden(true)
    }

    private func row<Leading: View, Title: View, Trailing: View>(
        _ item: StatusMenuItem, @ViewBuilder leading: () -> Leading, @ViewBuilder title: () -> Title,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        Button {
            perform(item)
        } label: {
            HStack(spacing: 10) {
                leading()
                title().lineLimit(1)
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 38)
            .background(menu.selected == item ? LayoutFlipStyle.hoverFill : .clear,
                        in: .rect(cornerRadius: LayoutFlipStyle.rowRadius))
            .contentShape(.rect(cornerRadius: LayoutFlipStyle.rowRadius))
        }
        .buttonStyle(.plain)
        .onHover { hover(item, $0) }
        .id(item)
    }
}
