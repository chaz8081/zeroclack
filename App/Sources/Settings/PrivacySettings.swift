import SwiftUI

/// Privacy: the promise, and opt-in history (ADR-015).
struct PrivacySettings: View {
    let history: HistoryStore
    let draft: DraftStore
    @Environment(\.openWindow) private var openWindow
    @State private var askingToTurnOff = false
    @State private var confirmingDeleteAll = false

    var body: some View {
        Form {
            Section {
                SettingsNote("Your audio and text never leave this Mac. zclack has no network access.")
            }
            Section("History") {
                Toggle("Save history", isOn: Binding(
                    get: { history.isEnabled },
                    set: { on in
                        if on || !history.hasEntries {
                            history.setEnabled(on)
                        } else {
                            askingToTurnOff = true // keep or delete what is saved
                        }
                    }))
                Toggle("Also save audio", isOn: Binding(
                    get: { history.savesAudio }, set: { history.setSavesAudio($0) }))
                    .disabled(!history.isEnabled)
                    .padding(.leading, 18)
                Toggle("Delete recordings after 30 days", isOn: Binding(
                    get: { history.recordingsExpire }, set: { history.setRecordingsExpire($0) }))
                    // Also with audio off: earlier recordings may still have a date.
                    .disabled(!history.savesAudio && !history.hasData)
                    .padding(.leading, 18)
                SettingsNote("Only the audio is deleted, never the text. Turning this off keeps every "
                    + "recording already saved.")
                SettingsNote(historyNote)
                HStack {
                    Button("Show History…") { openWindow(id: WindowID.history) }
                        .disabled(!history.isEnabled && !history.hasData)
                    // Enabled whenever a history folder exists, even one that can't be read.
                    Button("Delete All History…", role: .destructive) { confirmingDeleteAll = true }
                        .disabled(!history.hasData)
                }
                if let error = history.lastError {
                    SettingsNote(error, warning: true)
                }
            }
            Section("Draft") {
                Toggle(DraftText.switchName, isOn: Binding(
                    get: { draft.isEnabled }, set: { draft.setEnabled($0) }))
                SettingsNote(DraftText.switchNote)
            }
        }
        .formStyle(.grouped)
        .onAppear { history.load() }
        .confirmationDialog("Turn off history?", isPresented: $askingToTurnOff) {
            Button("Keep History") { history.setEnabled(false) }
            Button("Delete History", role: .destructive) { history.setEnabled(false, deletingExisting: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("No new dictations will be saved. Keep the \(history.items.count) saved on this Mac, "
                + "or delete them and their recordings now? Deleting can't be undone.")
        }
        .confirmationDialog("Delete all history?", isPresented: $confirmingDeleteAll) {
            Button("Delete All", role: .destructive) { history.deleteAll() }
        } message: {
            Text("Every saved dictation and recording is removed from this Mac at once. This can't be undone.")
        }
    }

    private var historyNote: String {
        if !history.isEnabled {
            return history.hasEntries
                ? "History is off: new dictations are not saved. Earlier entries are kept until you delete them."
                : "History is off: zclack keeps no history of your dictations or audio."
        }
        return "Each dictation's text, date and length are saved on this Mac"
            + (history.savesAudio ? ", with its audio" : "")
            + ". Never synced or backed up, and never the app you dictated into."
    }
}
