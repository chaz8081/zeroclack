import AppKit
import SwiftUI

/// The setup window as `AppModel` sees it; faked in tests.
@MainActor
protocol SetupWindowPresenting: AnyObject {
    var isVisible: Bool { get }
    func show()
    func close()
}

/// Hosts the setup checklist in a normal window (opened at launch until setup has been finished,
/// or when something is missing).
/// While the window is open it re-reads the permissions every second: macOS sends no
/// notification when Accessibility is granted.
@MainActor
final class SetupWindowController: NSObject, NSWindowDelegate, SetupWindowPresenting {
    private unowned let model: AppModel
    private var window: NSWindow?
    private var pollTask: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SetupView(model: model)))
            window.title = "Set Up zclack"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            // Follow the user to the active Space (System Settings may open on another one).
            window.collectionBehavior = [.moveToActiveSpace]
            window.delegate = self
            window.center() // once: later shows keep wherever the user moved it
            self.window = window
        }
        NSApplication.shared.activate()
        window?.makeKeyAndOrderFront(nil)
        startPolling()
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        pollTask?.cancel()
        pollTask = nil
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let before = (self.model.permissions.microphone, self.model.permissions.accessibility)
                self.model.permissions.refresh()
                self.model.updateSetup()
                let after = (self.model.permissions.microphone, self.model.permissions.accessibility)
                // A permission changed in System Settings: bring the checklist back into view
                // (without activating zclack) so the user sees the result after closing Settings.
                if before != after { self.window?.orderFrontRegardless() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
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
