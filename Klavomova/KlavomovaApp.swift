import AppKit
import KeySwitchPlatform
import KeySwitchUI
import SwiftUI

@main
struct KlavomovaApp: App {
    private let inputAccess = MacInputAccess()

    var body: some Scene {
        MenuBarExtra("Klavomova", systemImage: "keyboard") {
            VStack(spacing: 0) {
                InputAccessView(provider: inputAccess)
                Divider()
                HStack {
                    SettingsLink()
                    Spacer()
                    Button("Quit Klavomova") {
                        NSApplication.shared.terminate(nil)
                    }
                }
                .padding(12)
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            InputAccessView(provider: inputAccess)
        }
    }
}
