import SwiftUI

enum WindowID {
    static let acknowledgements = "acknowledgements"
    static let privacy = "privacy"
}

@main
struct ZclackApp: App {
    init() {
        AppBootstrap.run()
    }

    var body: some Scene {
        MenuBarExtra("zclack", systemImage: "waveform") {
            MenuContent()
        }
        Window("Acknowledgements", id: WindowID.acknowledgements) {
            DocumentWindowView(document: .licenses)
        }
        Window("Privacy", id: WindowID.privacy) {
            DocumentWindowView(document: .privacy)
        }
    }
}
