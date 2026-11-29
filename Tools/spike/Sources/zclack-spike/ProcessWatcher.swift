import Darwin
import Foundation

/// CPU time and memory of other processes with an exact executable name (e.g. Apple's
/// `localspeechrecognition` XPC service, which runs part of pipelines A and B).
///
/// Not thread-safe: `ResourceMonitor` calls it only from its sampling queue.
struct ProcessWatcher {
    struct Process {
        let name: String
        /// Running when the watcher began. Framework XPC services run one instance per client,
        /// so pre-existing instances usually serve other apps.
        let preexisting: Bool
        /// CPU seconds at first sight (0 for processes that started after `begin`).
        let firstCPU: Double
        var lastCPU: Double
        /// CPU seconds at the start of the run phase; nil if first seen after it (then 0 applies).
        var runBaseline: Double?
        var peakFootprint: UInt64
        var exited = false

        var totalCPU: Double { lastCPU - firstCPU }
        var runCPU: Double { max(0, lastCPU - (runBaseline ?? 0)) }
        /// Counted in totals: started during the measurement, or did measurable work during it.
        var active: Bool { !preexisting || totalCPU > 0.05 }
    }

    struct Summary {
        var loadCPU: Double
        var runCPU: Double
        /// Sum of per-process peak footprints of active processes; nil when nothing was watched.
        var peakFootprintMB: Double?
        var processes: [String]
    }

    let names: Set<String>
    private(set) var processes: [pid_t: Process] = [:]
    private var ticks = 0
    private static let timebase: (numer: Double, denom: Double) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (Double(info.numer), Double(info.denom))
    }()

    init(names: [String]) {
        self.names = Set(names)
    }

    mutating func begin() {
        for pid in discover() { track(pid, preexisting: true) }
    }

    /// Called every 100 ms. Discovers new processes once a second (to keep our own overhead low)
    /// and samples every known live process.
    mutating func sample() {
        if ticks % 10 == 0 {
            for pid in discover() where processes[pid] == nil { track(pid, preexisting: false) }
        }
        ticks += 1
        for (pid, process) in processes where !process.exited {
            guard let usage = Self.usage(pid) else {
                processes[pid]?.exited = true
                continue
            }
            processes[pid]?.lastCPU = usage.cpu
            processes[pid]?.peakFootprint = max(process.peakFootprint, usage.footprint)
        }
    }

    mutating func markRunStart() {
        ticks = 0  // force discovery so processes spawned during load are not counted as run CPU
        sample()
        for (pid, process) in processes { processes[pid]?.runBaseline = process.lastCPU }
    }

    func summary() -> Summary {
        let active = processes.filter { $0.value.active }
        let sortedActive = active.sorted { $0.key < $1.key }
        return Summary(
            loadCPU: active.values.reduce(0) { $0 + max(0, ($1.runBaseline ?? $1.firstCPU) - $1.firstCPU) },
            runCPU: active.values.reduce(0) { $0 + $1.runCPU },
            peakFootprintMB: names.isEmpty ? nil : Double(active.values.reduce(0) { $0 + $1.peakFootprint }) / 1_048_576,
            processes: sortedActive.map { pid, p in
                String(format: "%@[%d]%@ run CPU %.2fs, peak %.0f MB%@", p.name, pid, p.preexisting ? "" : " (new)",
                       p.runCPU, Double(p.peakFootprint) / 1_048_576, p.exited ? ", exited" : "")
            }
        )
    }

    private mutating func track(_ pid: pid_t, preexisting: Bool) {
        guard let usage = Self.usage(pid) else { return }
        let name = Self.name(pid) ?? "?"
        processes[pid] = Process(
            name: name, preexisting: preexisting,
            firstCPU: preexisting ? usage.cpu : 0, lastCPU: usage.cpu,
            // Set by markRunStart; a process first seen during the run counts from 0.
            runBaseline: nil,
            peakFootprint: usage.footprint
        )
    }

    /// Pids whose executable name equals one of `names`, excluding this process.
    private func discover() -> [pid_t] {
        guard !names.isEmpty else { return [] }
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size)))
        let me = getpid()
        return pids.prefix(max(0, count)).filter { pid in
            pid > 0 && pid != me && Self.name(pid).map(names.contains) == true
        }
    }

    private static func name(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func usage(_ pid: pid_t) -> (cpu: Double, footprint: UInt64)? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard result == 0 else { return nil }
        let ticks = Double(info.ri_user_time + info.ri_system_time)
        return (ticks * timebase.numer / timebase.denom / 1e9, info.ri_phys_footprint)
    }
}
