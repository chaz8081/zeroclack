import SwiftUI

/// The diagnostics of the running app, read again each time the window comes to the front.
struct DiagnosticsWindow: View {
    let model: AppModel
    @Environment(\.appearsActive) private var appearsActive
    @State private var report = ""

    var body: some View {
        DiagnosticsView(report: report)
            .onAppear(perform: read)
            .onChange(of: appearsActive) { _, active in
                if active { read() }
            }
    }

    private func read() {
        model.permissions.refresh()
        report = DiagnosticsReport.text(DiagnosticsReport.Values(model))
    }
}

extension DiagnosticsReport.Values {
    @MainActor
    init(_ model: AppModel) {
        self.init(
            app: AppVersion(), machine: .current(), microphone: model.permissions.microphone,
            paste: model.permissions.accessibility, speechModel: model.engines.speechModel,
            refinement: model.engines.refinement, aiCleanupAvailability: model.engines.aiCleanup,
            parakeetCopy: model.models.active(for: .speech)?.source,
            sileroCopy: model.models.active(for: .voiceActivity)?.source, hotkeyMode: model.hotkey.mode,
            hotkeyRegistered: model.hotkey.status != .unavailable,
            hotkeyClashes: model.hotkey.status == .sharedWithMacOS, cleanUpText: model.options.cleanupRules,
            aiCleanup: model.options.aiCleanup, refinesWithParakeet: model.options.speechMode == .parakeet,
            history: model.history.isEnabled, historyAudio: model.history.savesAudio,
            joinsDictations: model.options.joinsDictations, events: model.log.entries)
    }
}
