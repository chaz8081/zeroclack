import AppKit
import SwiftUI

/// Hosts the setup checklist in a normal window (opened at launch when something is missing).
@MainActor
final class SetupWindowController {
    private unowned let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SetupView(model: model)))
            window.title = "Set Up zclack"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            self.window = window
        }
        NSApplication.shared.activate()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }
}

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
            SetupRow(title: "Parakeet model (included)", detail: model.engines.refinement.setupDetail,
                     done: model.engines.refinement == .ready) { EmptyView() }
            HStack {
                Spacer()
                Button("Check Again") { model.recheck() }
            }
        }
        .padding(24)
        .frame(width: 520)
        .task {
            // macOS sends no notification when Accessibility is granted, so poll while open.
            while !Task.isCancelled {
                model.permissions.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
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
                 detail: "Lets zclack paste the text into the app you are using. Without it, zclack copies the text and you press ⌘V.",
                 done: model.permissions.accessibility) {
            HStack {
                Button("Allow…") { model.permissions.requestAccessibility() }
                Button("Open System Settings") { model.permissions.openSettings(Permissions.accessibilityPane) }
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
