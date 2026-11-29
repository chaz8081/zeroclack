import Darwin
import Foundation

/// Samples this process's physical footprint every 100 ms and CPU time at start/stop.
/// Apple's speech runs partly out of process; see ProcessWatcher for that share.
final class ResourceSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var baseline: UInt64 = 0
    private var peak: UInt64 = 0
    private var startCPU: Double = 0
    private var task: Task<Void, Never>?

    func start() {
        baseline = Self.footprint()
        peak = baseline
        startCPU = Self.cpuSeconds()
        task = Task.detached { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func stop() -> (peakDeltaMB: Double, cpuSeconds: Double) {
        task?.cancel()
        sample()
        let delta = lock.withLock { peak > baseline ? peak - baseline : 0 }
        return (Double(delta) / 1_048_576, Self.cpuSeconds() - startCPU)
    }

    private func sample() {
        let current = Self.footprint()
        lock.withLock { peak = max(peak, current) }
    }

    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
        let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
        return user + system
    }
}
