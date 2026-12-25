import SwiftUI
import ZclackCore

/// The dictation panel, connected to the app.
struct TranscriptView: View {
    let model: AppModel

    var body: some View {
        PanelRoot(content: model.panelContent, snapshot: model.panel.snapshot, level: { model.session.level },
                  stop: model.stopFromPanel, allow: allowApp, copy: model.panel.copyText, dismiss: model.panel.dismiss)
    }

    /// Allow…: macOS asks about the app that didn't get the text.
    func allowApp() {
        if let app = model.panel.askableApp { model.permissions.requestPaste(into: app) }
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

/// Everything in the panel's window, apart from the app: tests show it in a real panel.
struct PanelRoot: View {
    let content: PanelContent?
    let snapshot: TranscriptSnapshot
    var level: @MainActor () -> Float = { 0 }
    var stop: () -> Void = {}
    var allow: () -> Void = {}
    var copy: () -> Void = {}
    var dismiss: () -> Void = {}

    var body: some View {
        if let content {
            PanelBody(content: content, snapshot: snapshot, level: level, stop: stop, allow: allow, copy: copy, dismiss: dismiss)
        } else {
            // Never no size: AppKit resizes a window between nothing and its last size without
            // end until the app crashes.
            Color.clear.frame(width: 1, height: 1)
        }
    }
}

/// Draws `PanelContent`: a pill, or a card that grows with the text.
struct PanelBody: View {
    static let transcriptWidth: CGFloat = 520
    static let messageWidth: CGFloat = 380
    static let pillHeight: CGFloat = 38
    let content: PanelContent
    let snapshot: TranscriptSnapshot
    var level: @MainActor () -> Float = { 0 }
    var stop: () -> Void = {}
    var allow: () -> Void = {}
    var copy: () -> Void = {}
    var dismiss: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch content.shape {
        case .pill:
            WholePoints {
                HStack(spacing: 10) {
                    symbol
                    if let message = content.message { Text(message).font(.callout) }
                    if content.showsStop { PanelStopButton(action: stop) }
                }
                .padding(.horizontal, 14)
                .frame(height: Self.pillHeight)
                .fixedSize()
            }
            .background(.regularMaterial, in: Capsule())
        case .card:
            WholePoints {
                card
                    .padding(16)
                    .frame(width: content.showsTranscript ? Self.transcriptWidth : Self.messageWidth,
                           alignment: .leading)
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            if content.showsTranscript {
                LastLines {
                    // Five lines of the transcript's font, to measure.
                    Text(verbatim: "1\n2\n3\n4\n5").hidden().accessibilityHidden(true)
                    Text(TranscriptView.attributed(snapshot))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        // Fades in cleaned text only: live gray text changes with every hypothesis.
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2),
                                   value: TranscriptView.confirmedText(snapshot))
                }
                .font(.title3)
                .clipped()
                // The text's own accessibility element is as tall as all of its lines. VoiceOver
                // gets the whole transcript from an element over the five lines on screen instead.
                .accessibilityHidden(true)
                .overlay {
                    Color.clear
                        .allowsHitTesting(false)
                        .accessibilityElement()
                        .accessibilityAddTraits(.isStaticText)
                        .accessibilityLabel(String(TranscriptView.attributed(snapshot).characters))
                }
            }
            if let message = content.message {
                Text(message).font(.callout)
                    .foregroundStyle(content.showsTranscript ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if content.showsStop {
                HStack(spacing: 10) {
                    symbol
                    if let note = content.accuracyNote { Text(note).foregroundStyle(.secondary) }
                    Spacer()
                    if let hint = content.stopHint { Text(hint).foregroundStyle(.secondary) }
                    PanelStopButton(action: stop)
                }
                .font(.callout)
            }
            if content.showsCopy {
                HStack {
                    if content.showsAllow {
                        Button("Allow…", action: allow).accessibilityLabel("Allow pasting into this app")
                    }
                    Spacer()
                    Button("Copy", action: copy)
                    Button("Dismiss", action: dismiss).keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    @ViewBuilder private var symbol: some View {
        switch content.symbol {
        case .meter: LevelMeter(level: level)
        case .spinner: ProgressView().controlSize(.small).accessibilityHidden(true)
        case .checkmark: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
        case .none: EmptyView()
        }
    }
}

/// Rounds its one view's size up to whole points and centers it there. The panel's window takes
/// its size from the content, and at a fraction of a point (a card 84.5 pt tall) AppKit resizes
/// the window up and down without end until the app crashes.
private struct WholePoints: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(proposal)
        return CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: proposal)
    }
}

/// Shows the end of a long transcript, where the new words are: the second view at its full
/// height, but no taller than the first, and aligned to the bottom, so earlier lines are the
/// ones cut off. (A line limit with head truncation keeps the first lines and drops the middle.)
private struct LastLines: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = ProposedViewSize(width: proposal.width, height: nil)
        let text = subviews[1].sizeThatFits(width)
        return CGSize(width: text.width, height: min(text.height, subviews[0].sizeThatFits(width).height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = ProposedViewSize(width: bounds.width, height: nil)
        subviews[0].place(at: bounds.origin, proposal: width)
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading, proposal: width)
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
            Label("Stop", systemImage: "stop.fill").labelStyle(.iconOnly)
        }
        .buttonBorderShape(.circle)
        .allowsWindowActivationEvents(true)
        .help("Stop dictating and insert the text")
    }
}
