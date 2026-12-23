import SwiftUI

/// The Settings window (spec §5, ADR-014): hotkey, cleanup, speech and privacy (with history,
/// ADR-015). The cleanup
/// and hotkey-mode controls share their storage with the menu's.
struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "keyboard") }
            CleanupSettings(model: model)
                .tabItem { Label("Cleanup", systemImage: "wand.and.stars") }
            SpeechSettings(model: model)
                .tabItem { Label("Speech", systemImage: "waveform") }
            PrivacySettings(history: model.history)
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
        }
        .frame(width: 520, height: 360)
    }
}
