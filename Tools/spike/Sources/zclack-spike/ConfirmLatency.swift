import Foundation
import ZclackCore

/// Word-weighted confirmation latency, computed the same way for every pipeline.
///
/// Engines confirm in very different units (A/B: a few large segments; C: many small word runs),
/// and their spans follow engine-specific semantics. Pooling one value per confirm event would
/// weight them unequally, so each confirmed word contributes one sample instead: the n words of a
/// confirmed span are assumed evenly spread over it, and word i's latency is the wall time of the
/// confirm minus its estimated audio end. Spans are clipped to the reference speech end so trailing
/// silence an engine includes in a span cannot shrink the latency. Empty confirms contribute nothing.
func confirmWordLatencies(_ events: [TimedEvent], speechEnd: TimeInterval) -> [TimeInterval] {
    var latencies: [TimeInterval] = []
    for timed in events {
        guard case .confirmed(let text, let span) = timed.event else { continue }
        let n = TextNormalizer.words(text).count
        guard n > 0 else { continue }
        let end = min(span.end, speechEnd)
        let start = min(span.start, end)
        for i in 1...n {
            let wordEnd = start + (end - start) * Double(i) / Double(n)
            latencies.append(max(0, timed.wallClock - wordEnd))
        }
    }
    return latencies
}
