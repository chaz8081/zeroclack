import Foundation
import Observation
import ZclackCore

/// The models zclack can use: the copies inside the app, and copies the user imported, each
/// verified against the manifest shipped in the app (spec §3.6, ADR-016). Decides which copy each
/// role (Parakeet, Silero) loads from, and tells `AppModel` when that changes.
@MainActor
@Observable
final class ModelLibrary {
    enum ImportedState: Equatable {
        /// Its files changed since the last full check (or the manifest did): being re-checked.
        case checking
        case verified(checkedAt: Date)
        /// Failed the re-check; never used until it is imported again.
        case refused(String)
    }

    struct Message: Equatable {
        let text: String
        let isError: Bool
    }

    /// One model from one source, for Settings › Speech.
    struct Row: Identifiable, Equatable {
        let model: ModelManifest.Model
        let source: ModelSource
        /// nil for a bundled copy.
        let importedState: ImportedState?
        var choice: ModelChoice { ModelChoice(id: model.id, source: source) }
        var id: String { choice.storedValue }
        var isUsable: Bool {
            guard let importedState else { return true }
            if case .verified = importedState { return true }
            return false
        }
    }

    /// nil when the manifest is missing or damaged (`manifestProblem` says why): import is off and
    /// everything loads from the bundle, as before.
    let manifest: ModelManifest?
    let manifestProblem: String?
    let bundleRoot: URL
    let store: ModelStore?
    /// Model ids present in the app bundle. Bundled files are checked at build time by
    /// check-privacy.sh and sealed by the code signature, so they are not hashed at run time.
    private(set) var bundled: Set<String> = []
    private(set) var imported: [String: ImportedState] = [:]
    /// What an import, removal or check in progress is doing.
    private(set) var activity: String?
    /// The result of the last import or removal.
    private(set) var message: Message?
    /// Called when a role's active copy moves to another model root.
    @ObservationIgnored var onRootsChanged: (@MainActor (EngineHub.ModelRoots) -> Void)?
    @ObservationIgnored private var lastRoots: EngineHub.ModelRoots
    @ObservationIgnored private let defaults: UserDefaults

    init(
        manifest: Result<ModelManifest, ModelLocation.ManifestUnavailable> = ModelLocation.bundledManifest(),
        bundleRoot: URL = ModelLocation.root,
        storeRoot: URL = ModelLocation.importRoot,
        defaults: UserDefaults = .standard
    ) {
        self.bundleRoot = bundleRoot
        self.defaults = defaults
        lastRoots = EngineHub.ModelRoots(both: bundleRoot)
        switch manifest {
        case .success(let manifest):
            self.manifest = manifest
            manifestProblem = nil
            let store = ModelStore(root: storeRoot, manifest: manifest)
            self.store = store
            let fm = FileManager.default
            bundled = Set(manifest.models.map(\.id).filter {
                var isFolder: ObjCBool = false
                return fm.fileExists(atPath: bundleRoot.appending(path: "Models/\($0)").path, isDirectory: &isFolder)
                    && isFolder.boolValue
            })
            // Sizes and dates only (milliseconds); a changed copy is re-checked by checkChangedCopies().
            for model in manifest.models {
                switch store.quickState(of: model) {
                case .absent: break
                case .verified(let date): imported[model.id] = .verified(checkedAt: date)
                case .changed: imported[model.id] = .checking
                }
            }
        case .failure(let problem):
            self.manifest = nil
            manifestProblem = problem.reason
            store = nil
        }
        lastRoots = activeRoots
    }

    // MARK: Selection

    /// The copy `role` uses now (ADR-016): the user's choice if it is usable, else the bundled
    /// one, else a verified imported one.
    func active(for role: ModelManifest.Role) -> ModelChoice? {
        guard let manifest else { return nil }
        let verified = Set(imported.compactMap { id, state in
            if case .verified = state { id } else { nil }
        })
        return ModelSelection.active(for: role, in: manifest, bundled: bundled, imported: verified,
                                     preferred: preferred(for: role))
    }

    var activeRoots: EngineHub.ModelRoots {
        EngineHub.ModelRoots(speech: root(for: .speech), voiceActivity: root(for: .voiceActivity))
    }

    private func root(for role: ModelManifest.Role) -> URL {
        if active(for: role)?.source == .imported, let store { return store.root }
        return bundleRoot
    }

    func isActive(_ choice: ModelChoice) -> Bool {
        guard let role = manifest?.model(id: choice.id)?.role else { return false }
        return active(for: role) == choice
    }

    /// Bundled and imported copies, in manifest order.
    var rows: [Row] {
        guard let manifest else { return [] }
        return manifest.models.flatMap { model -> [Row] in
            var rows: [Row] = []
            if bundled.contains(model.id) { rows.append(Row(model: model, source: .bundled, importedState: nil)) }
            if let state = imported[model.id] { rows.append(Row(model: model, source: .imported, importedState: state)) }
            return rows
        }
    }

    func select(_ choice: ModelChoice) {
        guard let role = manifest?.model(id: choice.id)?.role else { return }
        defaults.set(choice.storedValue, forKey: Self.choiceKey(role))
        notifyIfRootsChanged()
    }

    private func preferred(for role: ModelManifest.Role) -> ModelChoice? {
        defaults.string(forKey: Self.choiceKey(role)).flatMap(ModelChoice.init(storedValue:))
    }

    private static func choiceKey(_ role: ModelManifest.Role) -> String { "modelChoice.\(role.rawValue)" }

    private func notifyIfRootsChanged() {
        let roots = activeRoots
        guard roots != lastRoots else { return }
        lastRoots = roots
        onRootsChanged?(roots)
    }

    // MARK: Import, removal, re-check

    /// Copies and verifies the model in `folder`. On success the imported copy becomes the
    /// active one for its role. The result is in `message`.
    func importModel(from folder: URL) async {
        guard let store, activity == nil else { return }
        activity = "Reading “\(folder.lastPathComponent)”…"
        message = nil
        let result = await Task.detached(priority: .userInitiated) { [weak self] () -> Result<ModelManifest.Model, ModelImportError> in
            do throws(ModelImportError) {
                return .success(try store.importModel(from: folder) { progress in
                    Task { @MainActor in self?.show(progress) }
                })
            } catch {
                return .failure(error)
            }
        }.value
        activity = nil
        switch result {
        case .success(let model):
            imported[model.id] = .verified(checkedAt: Date())
            select(ModelChoice(id: model.id, source: .imported))
            message = Message(
                text: "Imported \(model.displayName): all \(model.files.count) files match the fingerprints "
                    + "shipped in zclack. zclack now uses this copy.",
                isError: false)
        case .failure(let error):
            message = Message(text: "Not imported. \(error.localizedDescription)", isError: true)
        }
    }

    private func show(_ progress: ModelImportProgress) {
        guard activity != nil else { return } // finished meanwhile
        switch progress.phase {
        case .copying: activity = "Copying file \(progress.done + 1) of \(progress.total)…"
        case .verifying: activity = "Checking fingerprints: \(min(progress.done + 1, progress.total)) of \(progress.total)…"
        }
    }

    /// Deletes the imported copy. The engines move to the bundled copy first.
    func remove(_ model: ModelManifest.Model) async {
        guard let store, activity == nil, imported[model.id] != nil else { return }
        imported[model.id] = nil
        if preferred(for: model.role) == ModelChoice(id: model.id, source: .imported) {
            defaults.removeObject(forKey: Self.choiceKey(model.role))
        }
        notifyIfRootsChanged()
        activity = "Removing…"
        let result = await Task.detached { () -> Result<Void, ModelImportError> in
            do throws(ModelImportError) {
                try store.remove(model)
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        activity = nil
        switch result {
        case .success:
            message = Message(
                text: "Removed the imported copy of \(model.displayName)."
                    + (bundled.contains(model.id) ? " zclack uses the copy inside the app." : ""),
                isError: false)
        case .failure(let error):
            message = Message(text: error.localizedDescription, isError: true)
        }
    }

    /// Fully re-checks imported copies whose sizes or dates changed since their last check (or
    /// that were checked against another manifest). Run at launch; usually there is none.
    func checkChangedCopies() async {
        guard let store, let manifest else { return }
        for model in manifest.models where imported[model.id] == .checking {
            activity = "Checking the imported copy of \(model.displayName)…"
            let result = await Task.detached(priority: .utility) { () -> Result<Date, ModelImportError> in
                do throws(ModelImportError) {
                    return .success(try store.reverify(model))
                } catch {
                    return .failure(error)
                }
            }.value
            activity = nil
            switch result {
            case .success(let date): imported[model.id] = .verified(checkedAt: date)
            case .failure(let error): imported[model.id] = .refused(error.localizedDescription)
            }
            notifyIfRootsChanged()
        }
    }
}
