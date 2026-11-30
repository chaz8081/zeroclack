import Testing
@testable import FluidAudioEngine

@Test func enforceTurnsOfflineModeOn() {
    FluidOffline.enforce()
    #expect(FluidOffline.isEnforced)
}
