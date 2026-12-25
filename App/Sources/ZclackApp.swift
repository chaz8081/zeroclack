import SwiftUI

enum WindowID {
    static let acknowledgements = "acknowledgements"
    static let privacy = "privacy"
    static let settings = "settings"
    static let history = "history"
    static let diagnostics = "diagnostics"
}

/// Starts the model's launch work once the app has finished launching, not while SwiftUI is
/// still building the app.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set by ZclackApp.init, which creates the model after AppBootstrap.run().
    var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !AppModel.isHostingTests else { return }
        model?.launch()
    }

    /// Quit in the menu, ⌘Q, and logging out or shutting down.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !AppModel.isHostingTests, let warning = model?.quitWarning, !warning.confirm() { return .terminateCancel }
        // Here, not in applicationWillTerminate: AppKit has read promised clipboard text before that.
        model?.willQuit()
        return .terminateNow
    }
}

@main
struct ZclackApp: App {
    // Its initializer runs before init's body: AppDelegate must not create anything itself.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        AppBootstrap.run()
        // Created after AppBootstrap.run(): AppModel creates the FluidAudio engines (ADR-007).
        let model = AppModel()
        _model = State(initialValue: model)
        appDelegate.model = model
    }

    var body: some Scene {
        MenuBarExtra("zclack", systemImage: menuBarSymbol) {
            MenuContent(model: model)
        }
        // A Window scene, not SwiftUI's Settings scene: a menu-bar-only app opens it reliably
        // with openWindow and puts it in front itself (WindowFront), like the other windows (ADR-014).
        Window("zclack Settings", id: WindowID.settings) {
            SettingsView(model: model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        // Opt-in local history (ADR-015); the menu offers it only while it is on or has entries.
        Window("zclack History", id: WindowID.history) {
            HistoryView(history: model.history)
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled) // never reopens by itself at launch
        Window("Acknowledgements", id: WindowID.acknowledgements) {
            DocumentWindowView(document: .licenses)
        }
        Window("Privacy", id: WindowID.privacy) {
            DocumentWindowView(document: .privacy)
        }
        Window("zclack Diagnostics", id: WindowID.diagnostics) {
            DiagnosticsWindow(model: model)
        }
        .defaultSize(width: 520, height: 600)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }

    private var menuBarSymbol: String {
        if model.isDictating { return "waveform.circle.fill" }
        return model.menuStatus.blocksDictation ? "waveform.badge.exclamationmark" : "waveform"
    }
}
