import Foundation
import Testing
import ZclackCore
@testable import Zclack

/// The draft store against a temporary folder and its own preferences (ADR-029).
@MainActor
@Suite final class DraftStoreTests {
    private let suiteName = "dev.zclack.tests.draft.\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suiteName)!
    private let root = FileManager.default.temporaryDirectory.appending(path: "zclack-draft-\(UUID().uuidString)")
    private var folder: URL { root.appending(path: "Draft.noindex") }
    private var file: URL { folder.appending(path: "Draft.json") }
    private var time = Duration.zero

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeStore(on: Bool = true) -> DraftStore {
        let store = DraftStore(defaults: defaults, folder: folder, now: { [unowned self] in time })
        if on { store.setEnabled(true) }
        return store
    }

    private func speak(_ store: DraftStore, _ text: String, secure: Bool = false) {
        time += .seconds(3)
        store.update(isSecureInputActive: secure) { text }
        store.flush()
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func saved() -> String? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return (try? JSONDecoder().decode(DraftRecord.self, from: data))?.text
    }

    /// Every byte of every file under the temporary folder: nothing may hide in a second file.
    private func everythingOnDisk() -> String {
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return files.compactMap { try? Data(contentsOf: $0) }.map { String(decoding: $0, as: UTF8.self) }.joined()
    }

    private func plant(_ text: String, date: Date = Date(timeIntervalSince1970: 1000)) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(DraftRecord(text: text, date: date)).write(to: file)
    }

    // MARK: Off by default

    @Test func offByDefaultNothingIsWrittenAndNoFolderExists() {
        let store = makeStore(on: false)
        #expect(!store.isEnabled)
        #expect(store.previous() == nil)
        store.begin(isSecureInputActive: false)
        speak(store, "nothing of this")
        store.finish(.waiting("nor this"), isSecureInputActive: false)
        store.discard()
        store.flush()
        #expect(!exists(folder))
        #expect(!exists(root))
    }

    @Test func turningItOffRemovesTheDraftAndTheFolderAtOnce() {
        let store = makeStore()
        store.begin(isSecureInputActive: false)
        speak(store, "going away")
        #expect(saved() == "going away")
        store.setEnabled(false)
        #expect(!exists(folder))
        speak(store, "and more")
        store.finish(.waiting("and more"), isSecureInputActive: false)
        #expect(!exists(folder))
    }

    @Test func turningItOnMidDictationAppliesFromTheNextOne() {
        let store = makeStore(on: false)
        store.begin(isSecureInputActive: false)
        store.setEnabled(true)
        speak(store, "maybe a password was here")
        store.finish(.waiting("maybe a password was here"), isSecureInputActive: false)
        #expect(!exists(file))
    }

    @Test func anotherCopyTurningItOffStopsThisOne() {
        let store = makeStore()
        store.begin(isSecureInputActive: false)
        makeStore(on: false).setEnabled(false)
        speak(store, "after off")
        #expect(!exists(folder))
    }

    @Test func aLaunchWithTheSwitchOffRemovesWhatWasLeft() throws {
        try plant("left over")
        #expect(makeStore(on: false).previous() == nil)
        #expect(!exists(folder))
    }

    // MARK: The file

    @Test func theFileIsTheUsersOnlyAndKeptOutOfBackupsAndSpotlight() throws {
        let store = makeStore()
        store.begin(isSecureInputActive: false)
        speak(store, "private")
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
        #expect(folder.lastPathComponent.hasSuffix(".noindex"))
        #expect(exists(folder.appending(path: ".metadata_never_index")))
        #expect(getxattr(folder.path, "com.apple.metadata:com_apple_backup_excludeItem", nil, 0, 0, 0) > 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            == [".metadata_never_index", "Draft.json"])
        #expect(DraftStore.defaultFolder.path.contains("Application Support"))
    }

    @Test func textIsNotEvenReadUntilItIsDue() {
        let store = makeStore()
        store.begin(isSecureInputActive: false)
        speak(store, "one")
        time += .seconds(1)
        var read = false
        store.update(isSecureInputActive: false) {
            read = true
            return "two"
        }
        #expect(!read)
        #expect(saved() == "one")
    }

    @Test func pastedOrCopiedTextIsGoneWhenFinishReturns() {
        let store = makeStore()
        store.begin(isSecureInputActive: false)
        time += .seconds(3)
        store.update(isSecureInputActive: false) { "on its way" } // still being written
        store.finish(.delivered, isSecureInputActive: false)
        #expect(!exists(file))
        #expect(!everythingOnDisk().contains("on its way"))
    }

    // MARK: A password field

    @Test(arguments: ["at the start", "in the middle", "at the last look", "only at the end", "blocked by the paste"])
    func aDictationWithAPasswordFieldIsNotOnDisk(when: String) {
        let store = makeStore()
        store.begin(isSecureInputActive: when == "at the start")
        speak(store, "hunter2")
        if when == "in the middle" {
            speak(store, "hunter2 more", secure: true)
            #expect(!everythingOnDisk().contains("hunter2"))
            speak(store, "hunter2 after the field") // the field is no longer active
        }
        if when == "at the last look" { speak(store, "hunter2", secure: true) }
        let outcome: DraftRules.Outcome = when == "blocked by the paste" ? .blocked : .waiting("hunter2")
        store.finish(outcome, isSecureInputActive: when == "only at the end")
        #expect(!everythingOnDisk().contains("hunter2"))
        #expect(makeStore().previous() == nil)
    }

    @Test func aPasswordFieldTakesItsOwnDictationOutAndLeavesTheUnpastedText() {
        let store = makeStore()
        store.begin(isSecureInputActive: false)
        store.finish(.waiting("Earlier text."), isSecureInputActive: false)
        store.begin(isSecureInputActive: false)
        speak(store, "hunter2")
        #expect(saved() == "Earlier text.\n\nhunter2")
        speak(store, "hunter2", secure: true)
        #expect(saved() == "Earlier text.")
        store.finish(.waiting("hunter2"), isSecureInputActive: true)
        #expect(!everythingOnDisk().contains("hunter2"))
    }

    @Test func aPasswordFieldThatComesAndGoesBetweenWritesIsSeen() async {
        let store = makeStore()
        store.begin(isSecureInputActive: false)
        var looks = 0
        // Looks 100 ms apart. A field is active for the seventh only, well inside one write pause.
        await store.watch(
            sleep: { [unowned self] pause in
                time += pause
                looks += 1
                if looks == 50 { throw CancellationError() }
            },
            isSecureInputActive: { looks == 7 },
            text: { "hunter2 \(looks)" })
        store.flush()
        #expect(!everythingOnDisk().contains("hunter2"))
    }

    @Test func ifTakingThePasswordOutCannotBeWrittenTheFileGoes() throws {
        let store = makeStore()
        store.begin(isSecureInputActive: false)
        store.finish(.waiting("Earlier text."), isSecureInputActive: false)
        store.begin(isSecureInputActive: false)
        speak(store, "hunter2")
        // A folder where the half-written file goes, so that no write can succeed.
        try FileManager.default.createDirectory(
            at: folder.appending(path: "Draft.json.new"), withIntermediateDirectories: false)
        speak(store, "hunter2", secure: true)
        #expect(!exists(file))
        #expect(!everythingOnDisk().contains("hunter2"))
    }

    // MARK: The loop

    @Test func theLoopLooksEveryTenthOfASecondAndWritesEveryTwo() async {
        let store = makeStore()
        store.begin(isSecureInputActive: false)
        var looks = 0
        var seen: [String] = []
        await store.watch(
            sleep: { [unowned self] pause in
                #expect(pause == .milliseconds(100))
                store.flush()
                if let text = saved(), seen.last != text { seen.append(text) }
                time += pause
                looks += 1
                if looks == 70 { throw CancellationError() }
            },
            isSecureInputActive: { false },
            text: { "look \(looks)" })
        #expect(seen == ["look 0", "look 20", "look 40", "look 60"])
    }

    // MARK: After a crash

    @Test func theNextLaunchOffersTheTextAndKeepsItUntilDismiss() {
        do {
            let store = makeStore()
            store.begin(isSecureInputActive: false)
            speak(store, "Half a letter")
        } // gone without finish, as in a crash
        let second = makeStore()
        let found = second.previous()
        #expect(found?.text == "Half a letter")
        #expect(found.map { abs($0.date.timeIntervalSinceNow) < 60 } == true)
        #expect(saved() == "Half a letter") // a second crash would not lose it
        second.discard()
        #expect(!exists(file))
    }

    @Test func aDraftFromBeforeStaysWhenTheNextDictationIsPasted() throws {
        try plant("Older text")
        let store = makeStore()
        #expect(store.previous()?.date == Date(timeIntervalSince1970: 1000))
        store.begin(isSecureInputActive: false)
        speak(store, "new")
        store.finish(.delivered, isSecureInputActive: false)
        #expect(saved() == "Older text")
    }

    @Test(arguments: ["", "{\"text\":\"cut of", "{\"text\":\"  \",\"date\":0}", "\0\0\0\0"])
    func anEmptyOrDamagedDraftIsRemovedQuietly(contents: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: file)
        try Data("half".utf8).write(to: folder.appending(path: "Draft.json.new"))
        #expect(makeStore().previous() == nil)
        #expect(!exists(file))
        #expect(!exists(folder.appending(path: "Draft.json.new")))
    }

    // MARK: Two copies

    @Test func asSecondCopyLeavesARunningCopysDraftAlone() {
        let first = makeStore()
        first.begin(isSecureInputActive: false)
        speak(first, "first copy")

        let second = makeStore()
        #expect(second.previous() == nil)
        second.begin(isSecureInputActive: false)
        speak(second, "second copy")
        second.finish(.delivered, isSecureInputActive: false)
        second.begin(isSecureInputActive: false)
        second.finish(.waiting("second copy"), isSecureInputActive: false)
        second.discard()
        #expect(saved() == "first copy")

        first.finish(.delivered, isSecureInputActive: false)
        #expect(!exists(file))
        second.begin(isSecureInputActive: false)
        speak(second, "second copy, now free")
        #expect(saved() == "second copy, now free")
    }

    @Test func aCrashedCopysDraftIsNotOverwrittenBeforeItWasOffered() throws {
        let store = makeStore()
        try plant("from a crash")
        store.begin(isSecureInputActive: false)
        speak(store, "new words")
        store.finish(.delivered, isSecureInputActive: false)
        #expect(saved() == "from a crash")
    }

    // MARK: Outcomes

    @Test func outcomesFollowWhatThePanelKeeps() {
        func result(_ outcome: InsertionOutcome?, failure: String? = nil, text: String = "t") -> DraftRules.Outcome {
            .init(DictationResult(text: text, outcome: outcome, hitDeadline: false, failure: failure))
        }
        #expect(result(.pasted) == .delivered)
        #expect(result(.copiedOnly) == .delivered)
        #expect(result(.blockedBySecureInput, failure: "x") == .blocked)
        #expect(result(nil, failure: "x") == .waiting("t"))
        #expect(result(nil, failure: "x", text: "") == .nothing)
        #expect(result(nil) == .nothing)
    }
}
