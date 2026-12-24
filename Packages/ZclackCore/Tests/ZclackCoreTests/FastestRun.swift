/// The fastest of 5 runs: other suites and builds run at the same time, so one run can be slowed
/// by load, while slow code makes every run slow.
func fastestRun(_ work: () -> Void) -> Duration {
    let clock = ContinuousClock()
    return (0..<5).map { _ in clock.measure(work) }.min() ?? .zero
}
