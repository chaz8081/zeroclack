import FluidAudioEngine

/// Launch-time setup. Runs once, before any speech engine is created.
enum AppBootstrap {
    static func run() {
        // ADR-007/008: FluidAudio's model downloader must never run in the app.
        FluidOffline.enforce()
    }
}
