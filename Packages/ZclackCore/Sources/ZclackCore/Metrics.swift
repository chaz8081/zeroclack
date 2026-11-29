import Foundation
import Synchronization

public struct TimedEvent: Sendable, Equatable {
    /// Seconds since audio feed started. In real-time replay, audio time t is fed at wall time t.
    public let wallClock: TimeInterval
    public let event: RecognitionEvent

    public init(wallClock: TimeInterval, event: RecognitionEvent) {
        self.wallClock = wallClock
        self.event = event
    }
}

/// Thread-safe event log stamped with elapsed time since `start`.
public final class EventRecorder: Sendable {
    private let start: ContinuousClock.Instant
    private let storage = Mutex<[TimedEvent]>([])

    public init(start: ContinuousClock.Instant = ContinuousClock.now) {
        self.start = start
    }

    public func record(_ event: RecognitionEvent) {
        // Stamp inside the lock so array order equals wall-clock order.
        storage.withLock { $0.append(TimedEvent(wallClock: elapsed(), event: event)) }
    }

    public var timedEvents: [TimedEvent] { storage.withLock { $0 } }
    public var events: [RecognitionEvent] { timedEvents.map(\.event) }

    public func elapsed() -> TimeInterval {
        let parts = start.duration(to: ContinuousClock.now).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}

public struct LatencyReport: Sendable, Equatable, Codable {
    /// Speech onset to first text containing a word, emitted at or after onset.
    public var firstWord: TimeInterval?
    /// For each confirmed event: wall time minus the end of its audio span.
    public var confirmLatencies: [TimeInterval]
    /// End of audio feed to pipeline completion.
    public var stopToFinal: TimeInterval
}

public enum LatencyCalculator {
    public static func compute(
        events: [TimedEvent],
        speechOnset: TimeInterval,
        audioDuration: TimeInterval,
        finishedAt: TimeInterval
    ) -> LatencyReport {
        let first = events.first {
            $0.wallClock >= speechOnset && !TextNormalizer.words($0.event.text).isEmpty
        }
        let confirms: [TimeInterval] = events.compactMap { timed in
            guard case .confirmed(_, let span) = timed.event else { return nil }
            return max(0, timed.wallClock - span.end)
        }
        return LatencyReport(
            firstWord: first.map { $0.wallClock - speechOnset },
            confirmLatencies: confirms,
            stopToFinal: max(0, finishedAt - audioDuration)
        )
    }
}

public enum Stats {
    /// Linear-interpolated percentile, p in 0...100.
    public static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let rank = min(max(p, 0), 100) / 100 * Double(sorted.count - 1)
        let lo = Int(rank.rounded(.down))
        let hi = Int(rank.rounded(.up))
        return sorted[lo] + (sorted[hi] - sorted[lo]) * (rank - Double(lo))
    }

    public static func median(_ values: [Double]) -> Double? { percentile(values, 50) }
}

public enum Transcript {
    /// Final text: all confirmed segments ordered by audio start time.
    public static func final(from events: [RecognitionEvent]) -> String {
        events.enumerated()
            .compactMap { offset, event -> (TimeInterval, Int, String)? in
                guard case .confirmed(let text, let span) = event else { return nil }
                return (span.start, offset, text.trimmingCharacters(in: .whitespaces))
            }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            .map(\.2)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
