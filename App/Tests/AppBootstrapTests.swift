import FluidAudioEngine
import Testing
@testable import Zclack

/// The test bundle is hosted by the app, so `ZclackApp.init` has already run when this executes.
/// Nothing here calls `AppBootstrap.run()`: the check is that a real launch enforced offline mode.
@Test func launchEnforcedFluidOffline() {
    #expect(FluidOffline.isEnforced)
}
