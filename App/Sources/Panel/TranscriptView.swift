import SwiftUI
import ZclackCore

/// Panel content: status line, live transcript (confirmed text in primary color, tentative text
/// in gray), and Copy / Dismiss when text was not pasted.
struct TranscriptView: View {
    static let width: CGFloat = 560
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            let snapshot = model.session.snapshot
            if showsTranscript, !snapshot.isEmpty {
                Text(Self.attributed(snapshot))
                    .font(.title3)
                    .lineLimit(8)
                    .truncationMode(.head)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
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
        case .hidden, .notice: false
        }
    }

    @ViewBuilder private var header: some View {
        switch model.panelState {
        case .listening:
            Label("Listening", systemImage: "mic.fill").foregroundStyle(.red)
        case .finishing:
            Label("Finishing…", systemImage: "ellipsis")
        case .notice(let message), .kept(let message):
            Text(message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .hidden:
            EmptyView()
        }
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
