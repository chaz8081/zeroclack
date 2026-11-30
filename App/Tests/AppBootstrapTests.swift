import FluidAudioEngine
import Testing
@testable import Zclack

@Test func bootstrapEnforcesFluidOffline() {
    AppBootstrap.run()
    #expect(FluidOffline.isEnforced)
}
