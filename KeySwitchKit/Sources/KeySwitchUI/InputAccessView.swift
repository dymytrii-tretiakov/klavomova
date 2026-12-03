import AppKit
import KeySwitchCore
import SwiftUI

public struct InputAccessView: View {
    private let provider: any InputAccessProviding
    @State private var access: InputAccess

    public init(provider: any InputAccessProviding) {
        self.provider = provider
        _access = State(initialValue: provider.currentAccess())
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LayoutFlip")
                        .font(.title2.weight(.semibold))
                    Text(access.isReady ? "Input permissions granted" : "Set up input permissions")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "keyboard")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .frame(width: 48, height: 48)
                    .glassEffect(in: .rect(cornerRadius: 14))
                    .accessibilityHidden(true)
            }
            .labelStyle(.titleAndIcon)

            VStack(spacing: 12) {
                permissionRow("Input Monitoring", granted: access.canMonitorInput, permission: .inputMonitoring)
                Divider()
                permissionRow("Accessibility", granted: access.canUseAccessibility, permission: .accessibility)
            }

            HStack {
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
                    .buttonStyle(.glass)
            }
        }
        .padding(22)
        .frame(width: 350)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func permissionRow(
        _ title: LocalizedStringKey,
        granted: Bool,
        permission: InputPermission
    ) -> some View {
        HStack {
            Text(title)
            Spacer()
            if granted {
                Label("Granted", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                Button("Request Access") {
                    provider.request(permission)
                    refresh()
                }
                .accessibilityLabel(Text("Request \(Text(title)) access"))
            }
        }
    }

    private func refresh() {
        access = provider.currentAccess()
    }
}
