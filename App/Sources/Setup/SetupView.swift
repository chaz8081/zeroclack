import SwiftUI

/// First-run checklist (spec §5.2): permissions, Apple's speech model, the bundled Parakeet model.
struct SetupView: View {
    let model: AppModel
    @State private var confirmingDownload = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Set up zclack").font(.title2.bold())
            Text("zclack needs a few things before you can dictate. Speech is turned into text on this Mac; nothing is sent anywhere.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            microphoneRow
            accessibilityRow
            speechModelRow
            if model.speechMode == .appleOnly {
                SetupRow(title: "Parakeet model (included)",
                         detail: "Not used: Settings → Speech is set to Apple only.", done: true) { EmptyView() }
            } else {
                SetupRow(title: "Parakeet model (included)", detail: model.engines.refinement.setupDetail,
                         done: model.engines.refinement == .ready) { EmptyView() }
            }
            SetupRow(title: "AI cleanup (optional)",
                     detail: model.engines.aiCleanup.setupDetail(enabled: model.aiCleanup, cleanupRules: model.cleanupRules),
                     done: model.engines.aiCleanup.setupDone(enabled: model.aiCleanup)) { EmptyView() }
            HStack {
                Spacer()
                Button("Check Again") { model.recheck() }
            }
        }
        .padding(24)
        .frame(width: 520)
        .confirmationDialog("Download Apple's speech model?", isPresented: $confirmingDownload) {
            Button("Download") { Task { await model.engines.downloadSpeechModel() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("macOS will download Apple's English speech model from Apple, once, and keep it for zclack. zclack itself never connects to the internet. After this, dictation works offline.")
        }
    }

    private var microphoneRow: some View {
        SetupRow(title: "Microphone", detail: "zclack listens only while you dictate.",
                 done: model.permissions.microphone == .granted) {
            switch model.permissions.microphone {
            case .notDetermined:
                Button("Allow…") { Task { await model.permissions.requestMicrophone() } }
            case .denied:
                Button("Open System Settings") { model.permissions.openSettings(Permissions.microphonePane) }
            case .granted:
                EmptyView()
            }
        }
    }

    private var accessibilityRow: some View {
        SetupRow(title: "Paste into apps (Accessibility)",
                 detail: "Lets zclack paste the text into the app you are using. Without it, zclack copies the text and you press ⌘V. "
                     + "Allow… opens System Settings → Privacy & Security → Device Control and Data Access "
                     + "(Accessibility on older macOS) and shows Zclack in Finder: if zclack isn't listed, drag it in or click +. "
                     + "macOS applies a change here only after zclack restarts: turn zclack on, then click Restart zclack.",
                 done: model.permissions.accessibility) {
            VStack(alignment: .trailing) {
                Button("Allow…") { model.permissions.requestAccessibility() }
                Button("Restart zclack") { model.relaunch() }
            }
        }
    }

    private var speechModelRow: some View {
        let state = model.engines.speechModel
        return SetupRow(title: "Apple speech model", detail: state.setupDetail, done: state == .ready) {
            if state == .needsDownload {
                Button("Download…") { confirmingDownload = true }
            } else if case .failed = state {
                Button("Try Again") { model.recheck() }
            }
        }
    }
}

private struct SetupRow<Actions: View>: View {
    let title: String
    let detail: String
    let done: Bool
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.green : Color.secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !done { actions() }
        }
    }
}
