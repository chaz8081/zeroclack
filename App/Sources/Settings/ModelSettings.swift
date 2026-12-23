import AppKit
import SwiftUI
import ZclackCore

/// Settings › Dictation › Advanced (spec §3.6, ADR-016): the bundled and imported copies of each
/// model, which one is in use, "Import Model…" and "Remove". Nothing is downloaded: import copies
/// a folder the user chooses and checks every file against the manifest shipped in the app.
struct ModelsSection: View {
    let models: ModelLibrary
    @State private var removing: ModelManifest.Model?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Models").font(.headline).accessibilityAddTraits(.isHeader)
            if let problem = models.manifestProblem {
                SettingsNote("\(problem) Import is off; zclack uses the models inside the app.", warning: true)
            }
            ForEach(models.rows) { row in
                ModelRow(row: row, isActive: models.isActive(row.choice), isBusy: models.activity != nil,
                         select: { models.select(row.choice) }, remove: { removing = row.model })
            }
            HStack {
                Button("Import Model…", action: chooseFolder)
                    .disabled(models.manifest == nil || models.activity != nil)
                if let activity = models.activity {
                    ProgressView().controlSize(.small)
                    Text(activity).font(.callout).foregroundStyle(.secondary)
                }
            }
            if let message = models.message {
                SettingsNote(message.text, warning: message.isError)
            }
            SettingsNote("zclack can import only the models listed in the app ("
                + (models.manifest?.models.map(\.displayName).joined(separator: ", ") ?? "none")
                + "). Choose a model's folder, such as parakeet-tdt-0.6b-v3: zclack copies it into its own "
                + "storage and uses it only if every file matches the fingerprint shipped in the app. "
                + "Nothing is downloaded.")
        }
        .padding(.top, 8) // room under "Advanced"
        .confirmationDialog(
            "Remove the imported copy of \(removing?.displayName ?? "this model")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { model in
            Button("Remove", role: .destructive) { Task { await models.remove(model) } }
        } message: { model in
            Text(models.bundled.contains(model.id)
                ? "zclack goes back to the copy inside the app. You can import it again later."
                : "There is no copy inside this app, so zclack can't use \(model.displayName) until you import it again.")
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Import"
        panel.message = "Choose a model folder, such as parakeet-tdt-0.6b-v3. zclack copies it and checks every file."
        // The App Sandbox grants read access to the chosen folder only (user-selected read-only
        // entitlement, ADR-016), for as long as zclack runs: enough to copy it.
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await models.importModel(from: url) }
    }
}

private struct ModelRow: View {
    let row: ModelLibrary.Row
    let isActive: Bool
    let isBusy: Bool
    let select: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .accessibilityHidden(true) // "In use" or the Use button says it
            VStack(alignment: .leading, spacing: 2) {
                Text(row.model.displayName)
                Text(detail).font(.callout).foregroundStyle(row.isUsable ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if isActive {
                Text("In use").font(.callout).foregroundStyle(.secondary)
            } else if row.isUsable {
                Button("Use", action: select).disabled(isBusy)
                    .accessibilityLabel("Use the \(source) \(row.model.displayName)")
            }
            if row.source == .imported {
                Button("Remove", action: remove).disabled(isBusy)
                    .accessibilityLabel("Remove the imported \(row.model.displayName)")
            }
        }
    }

    private var source: String { row.source == .imported ? "imported" : "built-in" }

    private var detail: String {
        let license = row.model.license
        switch row.importedState {
        case nil: return "Inside the app · \(license)"
        case .checking?: return "Imported · checking its files before use…"
        case .verified(let date)?:
            return "Imported, checked \(date.formatted(date: .abbreviated, time: .omitted)) · \(license)"
        case .refused(let reason)?: return "Imported, not used. \(reason) Remove it or import it again."
        }
    }
}
