import SwiftUI

/// The Settings window (ADR-014, ADR-018).
struct SettingsView: View {
    let model: AppModel
    /// Dictation's Advanced group open from the start; set only to draw it.
    var showsAdvanced = false

    var body: some View {
        TabView(selection: Bindable(model).settingsTab) {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }.tag(AppModel.SettingsTab.general)
            DictationSettings(model: model, showsAdvanced: showsAdvanced)
                .tabItem { Label("Dictation", systemImage: "waveform") }.tag(AppModel.SettingsTab.dictation)
            PrivacySettings(history: model.history, draft: model.draft)
                .tabItem { Label("Privacy", systemImage: "hand.raised") }.tag(AppModel.SettingsTab.privacy)
            AboutSettings()
                .tabItem { Label("About", systemImage: "info.circle") }.tag(AppModel.SettingsTab.about)
        }
        // Whole points: the window takes its size from this view. Each tab scrolls.
        .frame(width: 540, height: 460)
    }
}
