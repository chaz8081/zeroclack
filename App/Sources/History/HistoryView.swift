import AVFoundation
import SwiftUI

/// The History window (ADR-015): saved dictations, newest first, with search, Copy, Play and
/// Delete. Everything it shows and plays is read from this Mac.
struct HistoryView: View {
    let history: HistoryStore
    @State private var search: HistorySearch
    @State private var player = HistoryPlayer()
    @State private var confirmingDeleteAll = false

    init(history: HistoryStore) {
        self.history = history
        _search = State(initialValue: HistorySearch { history.items })
    }

    var body: some View {
        @Bindable var search = search
        NavigationStack {
            Group {
                if history.items.isEmpty {
                    ContentUnavailableView(
                        "No History",
                        systemImage: "clock",
                        description: Text(history.isEnabled
                            ? "Dictations you make are saved here, on this Mac only."
                            : "History is off. Turn it on in Settings → Privacy."))
                } else if let query = search.queryWithoutResults {
                    ContentUnavailableView.search(text: query)
                } else {
                    List(search.shown) { item in
                        HistoryRow(item: item, history: history, player: player)
                    }
                }
            }
            .searchable(text: $search.query, prompt: "Search history")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    // Enabled whenever a history folder exists, even one that can't be read.
                    Button("Delete All…", systemImage: "trash", role: .destructive) { confirmingDeleteAll = true }
                        .disabled(!history.hasData)
                        .help("Delete every saved dictation and recording")
                }
            }
            .confirmationDialog("Delete all history?", isPresented: $confirmingDeleteAll) {
                Button("Delete All", role: .destructive) {
                    player.stop()
                    history.deleteAll()
                }
            } message: {
                Text("Every saved dictation and recording is removed from this Mac at once. This can't be undone.")
            }
            .safeAreaInset(edge: .bottom) {
                if let error = history.lastError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .padding(8)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 420)
        .onAppear { history.load() }
        .onDisappear { player.stop() }
        // An entry deleted elsewhere (Settings' Delete All, say) stops its playback.
        .onChange(of: history.items) { _, items in
            search.entriesChanged()
            if let id = player.playingID, !items.contains(where: { $0.id == id && $0.hasAudio }) { player.stop() }
        }
    }
}

private struct HistoryRow: View {
    let item: HistoryItem
    let history: HistoryStore
    let player: HistoryPlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Not selectable: copying goes through the Copy button (writeLocal, this Mac only).
            Text(item.text)
                .lineLimit(4)
            if item.hasAudio { recording }
            HStack(spacing: 10) {
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy", systemImage: "doc.on.doc") {
                    NSPasteboard.general.writeLocal(string: item.text) // this Mac only, like every zclack write
                }
                if item.hasAudio {
                    let playing = player.playingID == item.id
                    Button(playing ? "Stop" : "Play", systemImage: playing ? "stop.fill" : "play.fill") {
                        if playing {
                            player.stop()
                        } else if let url = history.audioURL(for: item) {
                            player.play(url, id: item.id)
                        }
                    }
                    Button("Delete Audio", systemImage: "waveform.slash") {
                        if playing { player.stop() }
                        history.deleteAudio(item.id)
                    }
                }
                Button("Delete", systemImage: "trash", role: .destructive) {
                    if player.playingID == item.id { player.stop() }
                    history.delete(item.id)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    /// How long the recording stays, and whether it is the whole dictation.
    private var recording: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let expires = item.audioExpires {
                    Text("Recording kept until \(expires.formatted(date: .abbreviated, time: .omitted)).")
                } else {
                    Text("Recording kept until you delete it.")
                }
                if item.audioCut {
                    Text("The recording holds only the first 10 minutes. The text is complete.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if item.audioExpires != nil {
                Button("Keep Recording") { history.keepRecording(item.id) }
                    .controlSize(.small)
                    .help("Don't delete this recording automatically")
            }
        }
    }

    private var details: String {
        let date = item.date.formatted(date: .abbreviated, time: .shortened)
        let duration = Duration.seconds(item.duration).formatted(.units(allowed: [.minutes, .seconds], width: .narrow))
        let outcome = switch item.outcome {
        case .pasted: "pasted"
        case .copied: "copied"
        case .kept: "not inserted"
        }
        var parts = [date, duration, outcome]
        if item.refined { parts.append("refined") }
        if item.aiCleanup { parts.append("AI cleanup") }
        return parts.joined(separator: " · ")
    }
}

/// Plays one saved recording at a time from its local file.
@MainActor
@Observable
final class HistoryPlayer {
    private(set) var playingID: UUID?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var delegate: Delegate?

    func play(_ url: URL, id: UUID) {
        stop()
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return }
        let delegate = Delegate { [weak self] in self?.finished(id) }
        player.delegate = delegate
        guard player.play() else { return }
        self.player = player
        self.delegate = delegate
        playingID = id
    }

    func stop() {
        player?.stop()
        player = nil
        delegate = nil
        playingID = nil
    }

    private func finished(_ id: UUID) {
        guard playingID == id else { return }
        stop()
    }

    private final class Delegate: NSObject, AVAudioPlayerDelegate {
        let onFinish: @MainActor () -> Void

        init(onFinish: @escaping @MainActor () -> Void) {
            self.onFinish = onFinish
        }

        nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
            let onFinish = self.onFinish
            Task { @MainActor in onFinish() }
        }
    }
}
