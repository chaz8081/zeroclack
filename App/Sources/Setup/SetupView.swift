import SwiftUI

/// Guided setup (ADR-018): one step at a time, ending with a real dictation.
struct SetupView: View {
    /// The same for every step, in whole points: the window takes its size from this view, and a
    /// fractional or empty size can make AppKit resize it without end. Fits the tallest state: the
    /// last step with a hotkey warning and an Open at Login error. The width fits the paste step's
    /// three buttons.
    static let size = CGSize(width: 500, height: 460)

    let model: AppModel

    var body: some View {
        Group {
            switch model.setup.flow.step {
            case .microphone: MicrophoneStep(model: model)
            case .speechModel: SpeechModelStep(model: model)
            case .paste: PasteStep(model: model)
            case .tryIt: TryItStep(model: model)
            }
        }
        .padding(28)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        // The window's timer covers the permissions; this covers the speech model.
        .onChange(of: model.setup.status) { model.setup.update() }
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
                Text("Microphone access is off. Turn on zclack in System Settings → Privacy & Security → Microphone.")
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
                Button("Download") { Task { await model.setup.downloadSpeechModel() } }
                    .buttonStyle(.borderedProminent)
            case .failed:
                Button("Try Again") { Task { await model.setup.retrySpeechModel() } }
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

    var body: some View {
        SetupStep(
            step: .paste, symbol: "text.cursor",
            text: "zclack pastes your words into the app you're using. macOS needs your permission for that."
        ) {
            VStack(alignment: .leading, spacing: 6) {
                if model.setup.flow.pasteStillOff { warning("Pasting is still off.") }
                if model.setup.flow.onlyChosenApps {
                    chosenApps
                } else if model.permissions.hasAppChoice {
                    appChoice
                } else {
                    oneSwitch
                }
                if model.setup.openedPasteSettings, model.panel.hasUnpastedText {
                    warning("To restart, copy or dismiss the text in zclack's panel first. A restart would lose it.")
                } else if model.setup.restartFailed {
                    warning(SetupModel.restartFailure)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            if model.setup.flow.onlyChosenApps {
                Button("Open System Settings") { model.setup.openPasteSettings() }
                Button("Continue") { model.setup.skipPaste() }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Skip, I'll Press ⌘V") { model.setup.skipPaste() }
                if model.setup.openedPasteSettings {
                    Button("Restart zclack") { model.setup.relaunch() }
                        .disabled(!model.setup.canRelaunch)
                }
                Button("Open System Settings") { model.setup.openPasteSettings() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    /// Before macOS 27.3.
    @ViewBuilder private var oneSwitch: some View {
        Text("1. Click **Open System Settings**. If macOS shows a message first, click the same button there.")
        Text("2. Turn on **zclack** in the list.")
        Text(model.setup.openedPasteSettings
            ? "Setup then continues by itself. If it doesn't, click **Restart zclack**."
            : "Setup then continues by itself.")
        Text("Not in the list? Click **+** below it and choose zclack in your Applications folder.")
            .font(.callout).foregroundStyle(.secondary).padding(.top, 4)
    }

    /// macOS 27.3 or later: no switch, but a list with + and a choice of apps.
    @ViewBuilder private var appChoice: some View {
        Text("1. Click **Open System Settings**. If macOS shows a message first, click the same button there.")
        Text("""
            2. Under **System & App Protection Override**, click **+**, then **Choose App…**, \
            and pick zclack in your Applications folder.
            """)
        Text("3. Pick **Choose Apps** and add the apps you dictate into. Set each one to **Always**.")
        Text(model.setup.openedPasteSettings
            ? "Setup shows when it worked. If it doesn't, click **Restart zclack**."
            : "Setup shows when it worked.")
        Text(Self.askFirst).font(.callout).foregroundStyle(.secondary).padding(.top, 4)
    }

    @ViewBuilder private var chosenApps: some View {
        Label {
            Text("zclack may paste into the apps you chose. In any other app it copies your words, and you press ⌘V.")
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
        Text("To add an app, click **Open System Settings**, then ⓘ next to zclack, then **+**. Set the app to **Always**.")
        Text(Self.askFirst).font(.callout).foregroundStyle(.secondary).padding(.top, 4)
    }

    private static let askFirst: LocalizedStringKey =
        "Apps start with **Ask First**. macOS then drops what zclack pastes until you agree, once a day."

    private func warning(_ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

struct TryItStep: View {
    let model: AppModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        SetupStep(
            step: .tryIt, symbol: "waveform",
            text: model.hotkey.mode == .holdToTalk
                ? "Hold \(model.hotkey.shortcutDisplay), say something, then let go."
                : "Press \(model.hotkey.shortcutDisplay), say something, then press it again."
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
            Button("Done") { model.setup.finish() }.buttonStyle(.borderedProminent)
        }
        .onAppear { focused = true }
    }

    static func hotkeyNote(error: String?, warning: String?) -> String? {
        // A warning already says what to do.
        error.map { "\($0) Choose another in Settings → General." } ?? warning
    }

    private var note: String? {
        if let problem = Self.hotkeyNote(error: model.hotkey.error, warning: model.hotkey.warning) { return problem }
        if !model.engines.canDictate { return "Loading Apple's speech model…" }
        if !model.permissions.accessibility { return "When zclack says \"Copied\", press ⌘V." }
        if model.permissions.onlyChosenApps {
            return "zclack pastes here and in the apps you chose. In any other app it copies, and you press ⌘V."
        }
        if model.options.speechMode == .parakeet, [.notStarted, .preparing].contains(model.engines.refinement) {
            return "Better accuracy is still loading (about 20 seconds, first time only)."
        }
        return nil
    }
}
