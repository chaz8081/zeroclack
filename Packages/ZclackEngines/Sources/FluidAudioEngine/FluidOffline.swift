import FluidAudio

/// zclack never downloads models at run time (ADR-004, ADR-007, ADR-008).
/// Call `enforce()` once at launch, before any FluidAudio engine is created.
public enum FluidOffline {
    public static func enforce() {
        ModelHub.offlineMode = true
    }

    public static var isEnforced: Bool {
        ModelHub.offlineMode
    }
}
