import FluidAudio
import Testing

@testable import FluidAudioEngine

@Test func enforceTurnsOfflineModeOn() {
    FluidOffline.enforce()
    #expect(FluidOffline.isEnforced)
}

@Test func enforceQuietsTheLibrarysLog() {
    FluidOffline.enforce()
    #expect(AppLogger.minimumLevel == .warning)
    #expect(!AppLogger.mirrorsToConsole)
}
