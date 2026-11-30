import SwiftUI

@main
struct ZclackApp: App {
    init() {
        AppBootstrap.run()
    }

    var body: some Scene {
        MenuBarExtra("zclack", systemImage: "waveform") {
            MenuContent()
        }
    }
}
