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
                Toggle("Clean Up Text", isOn: Bindable(model).cleanupRules)
                SettingsNote("Removes fillers such as \"um\", fixes spacing and capitals, and turns a spoken \"new line\" "
                    + "or \"new paragraph\" into a line break.")
            }
            Section {
                Toggle("AI Cleanup (Apple Intelligence)", isOn: Bindable(model).aiCleanup)
                    .disabled(!model.engines.aiCleanup.isAvailable)
                SettingsNote(aiDetail)
                if model.speechMode == .appleOnly {
                    SettingsNote("AI cleanup works on Parakeet's sentences, so it is not used while Recognition is set to Apple only.")
                }
            }
            Section {
                Picker("Recognition", selection: Bindable(model).speechMode) {
                    Text("Parakeet (best accuracy)").tag(AppModel.SpeechMode.parakeet)
                    Text("Apple only (fastest)").tag(AppModel.SpeechMode.appleOnly)
                }
                .pickerStyle(.radioGroup)
                switch model.speechMode {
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
            "\(reason) Dictation still works" + (model.cleanupRules ? "; zclack uses its cleanup rules." : ".")
        case .unknown:
            "Checking whether Apple Intelligence is available…"
        }
    }
}
