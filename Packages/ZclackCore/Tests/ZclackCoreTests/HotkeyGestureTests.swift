import Testing
@testable import ZclackCore

@Suite struct HotkeyGestureTests {
    @Test func holdToTalkStartsOnPressAndStopsOnRelease() {
        var gesture = HotkeyGesture(mode: .holdToTalk)
        #expect(gesture.pressed(isDictating: false) == .start)
        #expect(gesture.released(isDictating: true) == .stop)
    }

    @Test func repeatedPressWhileHeldIsIgnored() {
        var gesture = HotkeyGesture(mode: .holdToTalk)
        #expect(gesture.pressed(isDictating: false) == .start)
        #expect(gesture.pressed(isDictating: true) == nil)
        #expect(gesture.released(isDictating: true) == .stop)
    }

    @Test func holdReleaseWhenNotDictatingDoesNothing() {
        var gesture = HotkeyGesture(mode: .holdToTalk)
        _ = gesture.pressed(isDictating: true) // dictation was started from the menu
        #expect(gesture.released(isDictating: false) == nil)
    }

    @Test func toggleStartsThenStopsOnPresses() {
        var gesture = HotkeyGesture(mode: .toggle)
        #expect(gesture.pressed(isDictating: false) == .start)
        #expect(gesture.released(isDictating: true) == nil)
        #expect(gesture.pressed(isDictating: true) == .stop)
        #expect(gesture.released(isDictating: false) == nil)
    }

    @Test func releaseWithoutPressIsIgnored() {
        var gesture = HotkeyGesture(mode: .holdToTalk)
        #expect(gesture.released(isDictating: true) == nil)
    }

    @Test func modeRawValuesAreStable() {
        // Persisted in UserDefaults by the app.
        #expect(HotkeyMode.holdToTalk.rawValue == "holdToTalk")
        #expect(HotkeyMode.toggle.rawValue == "toggle")
    }
}
