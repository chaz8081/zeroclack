import SwiftUI

/// The Open at Login switch with what it needs from the user, in setup and in Settings.
struct OpenAtLogin: View {
    let loginItem: LoginItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Open at Login", isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) }))
                .disabled(!loginItem.isInstalled)
            if !loginItem.isInstalled {
                SettingsNote("This copy of zclack isn't in your Applications folder, so it can't open at login. "
                    + "Quit it and open the one in Applications.", warning: true)
            } else if loginItem.needsApproval {
                HStack {
                    SettingsNote("Allow zclack in Login Items to finish.")
                    Button("Open Login Items") { loginItem.openSystemSettings() }.controlSize(.small)
                }
            }
            if let error = loginItem.error {
                SettingsNote(error)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        // The user can change it in System Settings.
        .onAppear { loginItem.refresh() }
    }
}
