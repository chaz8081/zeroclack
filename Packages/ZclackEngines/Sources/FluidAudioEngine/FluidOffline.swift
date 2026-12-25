import FluidAudio

/// zclack never downloads models at run time (ADR-004, ADR-007, ADR-008).
/// Call `enforce()` once at launch, before any FluidAudio engine is created. It also quiets
/// FluidAudio's own log (ADR-028): only warnings and errors, and nothing on the console, so a
/// library line that quotes recognized text at a lower level is never written.
public enum FluidOffline {
    public static func enforce() {
        ModelHub.offlineMode = true
        AppLogger.minimumLevel = .warning
        AppLogger.mirrorsToConsole = false
    }

    public static var isEnforced: Bool {
        ModelHub.offlineMode
    }
}
