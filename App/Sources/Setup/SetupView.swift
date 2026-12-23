import SwiftUI

/// Guided setup (ADR-018): one step at a time, ending with a real dictation.
struct SetupView: View {
    /// The same for every step, in whole points: the window takes its size from this view, and a
    /// fractional or empty size can make AppKit resize it without end. Fits the tallest state: the
    /// last step with a hotkey warning and an Open at Login error. The width fits the paste step's
    /// three buttons.
    static let size = CGSize(width: 500, height: 460)

    let model: AppModel
    /// The paste step's state after its Open System Settings was clicked; set only to draw it.
    var openedPasteSettings = false

    var body: some View {
        Group {
            switch model.setup.step {
            case .microphone: MicrophoneStep(model: model)
            case .speechModel: SpeechModelStep(model: model)
            case .paste: PasteStep(model: model, openedSettings: openedPasteSettings)
            case .tryIt: TryItStep(model: model)
            }
        }
        .padding(28)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        // The window's timer covers the permissions; this covers the speech model.
        .onChange(of: model.setupStatus) { model.updateSetup() }
    }
}

/// The shared layout: picture and progress, title, text, the step's own content, then buttons.
/// Progress is at the top so the paste step's three buttons have the whole bottom row.
private struct SetupStep<Content: View, Buttons: View>: View {
    let step: SetupFlow.Step
    let symbol: String
    let text: String
    @ViewBuilder var content: () -> Content
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Image(systemName: symbol)
                    .font(.system(size: 34))
                    .foregroundStyle(.tint)
                    .frame(height: 44)
                    .accessibilityHidden(true)
                Spacer()
                Text("\(step.number) of \(SetupFlow.Step.allCases.count)")
                    .font(.callout).foregroundStyle(.secondary)
                    .accessibilityLabel("Step \(step.number) of \(SetupFlow.Step.allCases.count)")
            }
            Text(step.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            content()
            Spacer(minLength: 0)
            HStack {
                Spacer()
                buttons()
            }
        }
    }
}

private struct MicrophoneStep: View {
    let model: AppModel

    var body: some View {
        SetupStep(
            step: .microphone, symbol: "mic.fill",
            text: "It listens only while you dictate. Your voice is turned into text on this Mac and never leaves it."
        ) {
            if model.permissions.microphone == .denied {
                Text("Microphone access is off. Turn on Zclack in System Settings → Privacy & Security → Microphone.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            if model.permissions.microphone == .denied {
                Button("Open System Settings") { model.permissions.openSettings(Permissions.microphonePane) }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Allow Microphone") {
                    Task {
                        await model.permissions.requestMicrophone()
                        model.prepareMicrophone()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct SpeechModelStep: View {
    let model: AppModel

    var body: some View {
        // The text is the consent: it says who downloads what, before the button does it.
        SetupStep(
            step: .speechModel, symbol: "arrow.down.circle.fill",
            text: "macOS downloads Apple's English speech model from Apple, once. After that, dictation works "
                + "offline. zclack itself never goes online."
        ) {
            switch model.engines.speechModel {
            case .unknown, .checking:
                progress("Checking…")
            case .downloading:
                progress("Downloading. This can take a few minutes.")
            case .preparing:
                progress("Loading…")
            case .failed(let message):
                Text(message).fixedSize(horizontal: false, vertical: true)
            case .unsupported:
                Text("This Mac doesn't support Apple's English speech model, so zclack can't dictate here.")
                    .fixedSize(horizontal: false, vertical: true)
            case .needsDownload, .ready:
                EmptyView()
            }
        } buttons: {
            switch model.engines.speechModel {
            case .needsDownload:
                Button("Download") { Task { await model.downloadSpeechModel() } }
                    .buttonStyle(.borderedProminent)
            case .failed:
                Button("Try Again") { Task { await model.retrySpeechModel() } }
                    .buttonStyle(.borderedProminent)
            case .unknown, .checking, .downloading, .preparing, .unsupported, .ready:
                EmptyView()
            }
        }
    }

    private func progress(_ label: String) -> some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(label)
        }
    }
}

private struct PasteStep: View {
    let model: AppModel
    @State private var openedSettings: Bool

    init(model: AppModel, openedSettings: Bool) {
        self.model = model
        _openedSettings = State(initialValue: openedSettings)
    }

    var body: some View {
        SetupStep(
            step: .paste, symbol: "text.cursor",
            text: "zclack pastes your words into the app you're using. macOS asks you to allow that, and applies it "
                + "when zclack restarts."
        ) {
            VStack(alignment: .leading, spacing: 6) {
                if model.setup.pasteStillOff {
                    Label {
                        Text("Pasting is still off.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                Text("""
                1. Open System Settings. zclack takes you to **Device Control and Data Access** \
                (**Accessibility** on older versions of macOS).
                """)
                Text("2. Turn on **Zclack**. If it isn't listed, drag it in from the Finder window that opens.")
                Text("3. Come back and restart zclack. Setup continues right here.")
            }
            .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Skip, I'll Press ⌘V") { model.skipPasteSetup() }
            if openedSettings {
                Button("Open System Settings") { model.permissions.requestAccessibility() }
                Button("Restart zclack") { model.relaunch() }.buttonStyle(.borderedProminent)
            } else {
                Button("Open System Settings") {
                    openedSettings = true
                    model.permissions.requestAccessibility()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct TryItStep: View {
    let model: AppModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        SetupStep(
            step: .tryIt, symbol: "waveform",
            text: model.hotkeyMode == .holdToTalk
                ? "Hold \(model.shortcutDisplay), say something, then let go."
                : "Press \(model.shortcutDisplay), say something, then press it again."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                // A real text field and a real paste: the same path as in any other app.
                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(height: 72)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
                    .focused($focused)
                    .accessibilityLabel("Try dictating here")
                if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
                OpenAtLogin(loginItem: model.loginItem)
            }
            .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            // Not the default button: Return belongs to the text field.
            Button("Done") { model.finishSetup() }.buttonStyle(.borderedProminent)
        }
        .onAppear {
            focused = true
            model.loginItem.refresh()
        }
    }

    private var note: String? {
        if let problem = model.hotkeyError ?? model.hotkeyWarning { return problem }
        if !model.engines.canDictate { return "Loading Apple's speech model…" }
        if !model.permissions.accessibility { return "When zclack says \"Copied\", press ⌘V." }
        if model.speechMode == .parakeet, [.notStarted, .preparing].contains(model.engines.refinement) {
            return "Better accuracy is still loading (about 20 seconds, first time only)."
        }
        return nil
    }
}

private struct OpenAtLogin: View {
    let loginItem: LoginItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Open at Login", isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) }))
                .disabled(!loginItem.isInstalled)
            if !loginItem.isInstalled {
                Text("Available when zclack is in your Applications folder.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if loginItem.needsApproval {
                HStack {
                    Text("Allow Zclack in Login Items to finish.").font(.callout).foregroundStyle(.secondary)
                    Button("Open Login Items") { loginItem.openSystemSettings() }.controlSize(.small)
                }
            }
            if let error = loginItem.error {
                Text(error).font(.callout).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
