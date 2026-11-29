import Darwin
import Foundation

/// CPU and memory accounting for one pipeline run, split into a load phase (`prepare()`) and a
/// run phase (replaying fixtures). Samples every 100 ms on a dedicated dispatch queue, not the
/// Swift cooperative pool, so a busy pipeline cannot starve the sampler.
///
/// - In-process CPU: `getrusage(RUSAGE_SELF)` at start, run start, and stop.
/// - In-process memory: peak physical footprint (max of 100 ms samples and the kernel's lifetime
///   peak `ledger_phys_footprint_peak`) minus the footprint at `start()`, i.e. before the pipeline
///   is created. It therefore includes model load.
/// - External processes: see `ProcessWatcher`. Neural Engine work done in system daemons
///   (`aned`, `ANECompilerService`) is not counted.
final class ResourceMonitor: @unchecked Sendable {
    struct Report {
        var loadCPUSeconds: Double
        var runCPUSeconds: Double
        var peakMemDeltaMB: Double
        var external: ProcessWatcher.Summary
    }

    private let queue = DispatchQueue(label: "dev.zclack.spike.resources", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    // State below is touched only on `queue`.
    private var watcher: ProcessWatcher
    private var baselineFootprint: UInt64 = 0
    private var peakFootprint: UInt64 = 0
    private var startCPU: Double = 0
    private var runStartCPU: Double = 0

    init(watch: [String]) {
        watcher = ProcessWatcher(names: watch)
    }

    func start() {
        queue.sync {
            baselineFootprint = Self.footprint().current
            peakFootprint = baselineFootprint
            startCPU = Self.cpuSeconds()
            watcher.begin()
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.sample() }
        timer.resume()
        self.timer = timer
    }

    /// Call after `prepare()`: CPU from here on is run CPU.
    func markRunStart() {
        queue.sync {
            runStartCPU = Self.cpuSeconds()
            sample()
            watcher.markRunStart()
        }
    }

    func stop() -> Report {
        timer?.cancel()
        timer = nil
        return queue.sync {
            let endCPU = Self.cpuSeconds()
            sample()
            let kernelPeak = Self.footprint().peak
            let peak = max(peakFootprint, kernelPeak)
            return Report(
                loadCPUSeconds: runStartCPU - startCPU,
                runCPUSeconds: endCPU - runStartCPU,
                peakMemDeltaMB: Double(peak > baselineFootprint ? peak - baselineFootprint : 0) / 1_048_576,
                external: watcher.summary()
            )
        }
    }

    /// On `queue`.
    private func sample() {
        peakFootprint = max(peakFootprint, Self.footprint().current)
        watcher.sample()
    }

    static func footprint() -> (current: UInt64, peak: UInt64) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (info.phys_footprint, UInt64(max(0, info.ledger_phys_footprint_peak)))
    }

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
        let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
        return user + system
    }
}
