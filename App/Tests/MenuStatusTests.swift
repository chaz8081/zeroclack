import Testing
import ZclackCore
@testable import Zclack

@Suite struct MenuStatusTests {
    private func status(
        _ phase: DictationSession.Phase = .idle, needsSetup: Bool = false, ready: Bool = true,
        canPaste: Bool = true, hotkey: MenuStatus.Hotkey = .working, downloading: Bool = false
    ) -> MenuStatus {
        MenuStatus(phase: phase, needsSetup: needsSetup, speechModelReady: ready, downloadingSpeechModel: downloading,
                   canPaste: canPaste, hotkey: hotkey)
    }

    @Test func workingStatesAreShortAndHaveNoProblem() {
        #expect(status().line == "Ready")
        #expect(status(canPaste: false).line == "Ready (copies only)")
        #expect(status(ready: false).line == "Loading speech model…")
        #expect(status(.listening).line == "Listening")
        #expect(status(.finishing).line == "Finishing…")
        #expect(status(.draining).line == "Finishing…")
        #expect(status(canPaste: false).problem == nil) // skipping paste is a choice, not a problem
    }

    @Test func aDownloadIsNotCalledLoading() {
        #expect(status(ready: false, downloading: true).line == "Downloading speech model…")
        #expect(status(hotkey: .unavailable, downloading: true).line == "Hotkey not working")
    }

    @Test func aProblemIsNamedInTheStatusLine() {
        #expect(status(needsSetup: true).line == "Setup needed")
        #expect(status(hotkey: .unavailable).line == "Hotkey not working")
        #expect(status(hotkey: .reserved).line == "Hotkey not working")
        #expect(status(hotkey: .sharedWithMacOS).line == "Hotkey also used by macOS")
    }

    @Test func eachProblemHasOneFix() {
        #expect(status(needsSetup: true).problem?.title == "Finish Setup…")
        #expect(status(hotkey: .unavailable).problem?.title == "Choose Another Hotkey…")
        #expect(status(hotkey: .reserved).problem?.title == "Choose Another Hotkey…")
        #expect(status(hotkey: .sharedWithMacOS).problem?.title == "Fix Hotkey Conflict…")
    }

    @Test func setupComesBeforeTheHotkey() {
        #expect(status(needsSetup: true, hotkey: .unavailable).problem == .setup)
    }

    @Test func onlyBlockingProblemsWarnInTheMenuBar() {
        #expect(status(needsSetup: true).blocksDictation)
        #expect(status(hotkey: .unavailable).blocksDictation)
        #expect(!status(hotkey: .sharedWithMacOS).blocksDictation)
        #expect(!status().blocksDictation)
    }
}
