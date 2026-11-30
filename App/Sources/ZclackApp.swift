import SwiftUI

enum WindowID {
    static let acknowledgements = "acknowledgements"
    static let privacy = "privacy"
}

@main
struct ZclackApp: App {
    @State private var model: AppModel

    init() {
        AppBootstrap.run()
        // Created after AppBootstrap.run(): AppModel creates the FluidAudio engines (ADR-007).
        let model = AppModel()
        _model = State(initialValue: model)
        if !AppModel.isHostingTests { model.launch() }
    }

    var body: some Scene {
        MenuBarExtra("zclack", systemImage: model.isDictating ? "waveform.circle.fill" : "waveform") {
            MenuContent(model: model)
        }
        Window("Acknowledgements", id: WindowID.acknowledgements) {
            DocumentWindowView(document: .licenses)
        }
        Window("Privacy", id: WindowID.privacy) {
            DocumentWindowView(document: .privacy)
        }
    }
}
