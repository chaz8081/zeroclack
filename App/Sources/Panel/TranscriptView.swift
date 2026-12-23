import SwiftUI
import ZclackCore

/// Panel content: status line (with Stop while listening), live transcript (confirmed text in
/// primary color, tentative text in gray), and Copy / Dismiss when text was not pasted.
struct TranscriptView: View {
    static let width: CGFloat = 560
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                header
                if model.panelState == .listening {
                    Spacer()
                    Text(model.stopHint)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    PanelStopButton { model.stopFromPanel() }
                }
            }
            let snapshot = model.session.snapshot
            if showsTranscript, !snapshot.isEmpty {
                Text(Self.attributed(snapshot))
                    .font(.title3)
                    .lineLimit(8)
                    .truncationMode(.head)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    // Fades in cleaned text only: live gray text changes with every hypothesis.
                    .animation(.easeOut(duration: 0.2), value: Self.confirmedText(snapshot))
            }
            if case .kept = model.panelState {
                HStack {
                    Spacer()
                    Button("Copy") { model.copyLastText() }
                    Button("Dismiss") { model.dismissPanel() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(16)
        .frame(width: Self.width, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var showsTranscript: Bool {
        switch model.panelState {
        case .listening, .finishing, .kept: true
        case .hidden, .pasted, .nothingHeard, .notice: false
        }
    }

    @ViewBuilder private var header: some View {
        switch model.panelState {
        case .listening:
            Label {
                let listening = Text("Listening").foregroundStyle(.red)
                if let accuracyNote = model.accuracyNote {
                    let note = Text("· \(accuracyNote)").foregroundStyle(.secondary)
                    Text("\(listening) \(note)")
                } else {
                    listening
                }
            } icon: {
                Image(systemName: "mic.fill").foregroundStyle(.red)
            }
        case .finishing:
            Label(model.accuracyNote.map { "Finishing… · \($0)" } ?? "Finishing…", systemImage: "ellipsis")
        case .pasted:
            Text("Pasted")
        case .nothingHeard:
            Text("Didn't catch that")
        case .notice(let message), .kept(let message):
            Text(message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .hidden:
            EmptyView()
        }
    }

    /// The confirmed runs' text: it changes only when a segment is final or cleaned.
    static func confirmedText(_ snapshot: TranscriptSnapshot) -> String {
        snapshot.runs.filter { $0.style == .confirmed }.map(\.text).joined(separator: " ")
    }

    static func attributed(_ snapshot: TranscriptSnapshot) -> AttributedString {
        var result = AttributedString()
        for (index, run) in snapshot.runs.enumerated() {
            var piece = AttributedString((index == 0 ? "" : " ") + run.text)
            piece[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] =
                run.style == .confirmed ? Color.primary : Color.secondary
            result += piece
        }
        return result
    }
}

/// Stops dictation from the panel. The panel is never key while listening and never activates
/// zclack, so the button must act on the first click: `allowsWindowActivationEvents` makes the
/// hosting view accept first mouse for it (SwiftUI buttons usually do already; this keeps it
/// explicit). The click neither makes the panel key nor activates zclack, so the app being
/// dictated into keeps keyboard focus.
struct PanelStopButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Stop", systemImage: "stop.fill")
        }
        .allowsWindowActivationEvents(true)
        .help("Stop dictating and insert the text")
    }
}
