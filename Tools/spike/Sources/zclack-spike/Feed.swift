import Foundation
import ZclackCore

/// A consumer that pulls a chunk more than this long after its deadline marks the run "not real-time".
let notRealtimeLagThreshold: TimeInterval = 0.3

/// Per-utterance record of how the pipeline consumed the replay feed.
final class FeedProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var nextIndex = 0
    private var firstPullAt: TimeInterval?
    private var maxLag: TimeInterval?

    /// Claims the next chunk index and records the pull time against that chunk's deadline.
    fileprivate func pull(at now: TimeInterval, deadline: (Int) -> TimeInterval?) -> Int {
        lock.withLock {
            let index = nextIndex
            nextIndex += 1
            if firstPullAt == nil { firstPullAt = now }
            if let deadline = deadline(index) { maxLag = max(maxLag ?? -.infinity, now - deadline) }
            return index
        }
    }

    /// Seconds from feed start to the first chunk pulled.
    var firstPull: TimeInterval? { lock.withLock { firstPullAt } }
    /// Max of (pull time - chunk deadline) over all chunks; positive means the consumer fell behind.
    /// nil in fast mode (no deadlines) or when nothing was pulled.
    var maxConsumerLag: TimeInterval? { lock.withLock { maxLag } }
}

/// Pull-based feed of 100 ms chunks. In real time, each pull waits until the chunk's audio end
/// time (its deadline) has passed, like a microphone delivering buffers; a consumer that pulls
/// late gets the chunk immediately and the lateness is recorded in `probe`.
func replayStream(_ samples: [Float], start: ContinuousClock.Instant, realtime: Bool, probe: FeedProbe) -> AsyncStream<AudioChunk> {
    let chunks = AudioChunk.split(samples)
    return AsyncStream(unfolding: {
        let now = seconds(start.duration(to: .now))
        let index = probe.pull(at: now) { index in
            realtime && index < chunks.count ? chunks[index].endTime : nil
        }
        guard index < chunks.count else { return nil }
        let chunk = chunks[index]
        if realtime {
            try? await Task.sleep(until: start + .seconds(chunk.endTime), tolerance: .zero, clock: .continuous)
        }
        return chunk
    })
}
