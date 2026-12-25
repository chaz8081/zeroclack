import SwiftUI

struct DictationSettings: View {
    let model: AppModel
    @State private var showsAdvanced: Bool

    init(model: AppModel, showsAdvanced: Bool = false) {
        self.model = model
        _showsAdvanced = State(initialValue: showsAdvanced)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Clean Up Text", isOn: Bindable(model.options).cleanupRules)
                SettingsNote("Removes fillers such as \"um\", fixes spacing and capitals, and turns a spoken \"new line\" "
                    + "or \"new paragraph\" into a line break.")
            }
            Section {
                Toggle("AI Cleanup (Apple Intelligence)", isOn: Bindable(model.options).aiCleanup)
                    .disabled(!model.engines.aiCleanup.isAvailable)
                SettingsNote(aiDetail)
                if model.options.speechMode == .appleOnly {
                    SettingsNote("AI cleanup works on Parakeet's sentences, so it is not used while Recognition is set to Apple only.")
                }
            }
            Section {
                Toggle("Join Dictations in a Row (Trial)", isOn: Bindable(model.options).joinsDictations)
                SettingsNote("When you dictate again in the same app without typing or clicking in between, zclack adds "
                    + "the missing space, and no capital in the middle of a sentence. For this it asks macOS how many "
                    + "keys and clicks there were, never which.")
            }
            Section {
                Picker("Recognition", selection: Bindable(model.options).speechMode) {
                    Text("Parakeet (best accuracy)").tag(DictationOptions.SpeechMode.parakeet)
                    Text("Apple only (fastest)").tag(DictationOptions.SpeechMode.appleOnly)
                }
                .pickerStyle(.radioGroup)
                switch model.options.speechMode {
                case .parakeet:
                    SettingsNote("Apple's recognizer shows live text, then Parakeet re-transcribes each sentence for "
                        + "better accuracy. \(model.engines.refinement.setupDetail)")
                case .appleOnly:
                    SettingsNote("Apple's recognizer alone: nothing is refined and Parakeet is not loaded at launch. "
                        + "Fewer words come out right, and AI cleanup is not used.")
                }
                SettingsNote("Applies from the next dictation. Both run on this Mac.")
            }
            Section {
                // Under Advanced, the copy's own row says it, with the reason.
                if !showsAdvanced, let notice = model.models.refusedChoiceNotice {
                    SettingsNote(notice, warning: true)
                }
                DisclosureGroup("Advanced", isExpanded: $showsAdvanced) {
                    ModelsSection(models: model.models)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.engines.checkAICleanup(prewarm: false) }
    }

    private var aiDetail: String {
        switch model.engines.aiCleanup {
        case .available:
            "Apple Intelligence's on-device model removes false starts and restarts. The text stays on this Mac."
        case .unavailable(let reason):
            "\(reason) Dictation still works" + (model.options.cleanupRules ? "; zclack uses its cleanup rules." : ".")
        case .unknown:
            "Checking whether Apple Intelligence is available…"
        }
    }
}
