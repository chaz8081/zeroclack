import Testing
@testable import ZclackCore

private func approx(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-9 } ?? false }

@Test func latencyIgnoresEmptyHypotheses() {
    let events = [
        TimedEvent(wallClock: 0.9, event: .hypothesis(text: " ", audioEnd: 0.8)),
        TimedEvent(wallClock: 1.0, event: .hypothesis(text: "hi", audioEnd: 0.9)),
        TimedEvent(wallClock: 2.0, event: .confirmed(text: "hi there", span: TimeSpan(start: 0.5, end: 1.5))),
        TimedEvent(wallClock: 3.5, event: .confirmed(text: "again", span: TimeSpan(start: 2.0, end: 3.0))),
    ]
    let report = LatencyCalculator.compute(events: events, speechOnset: 0.5, audioDuration: 3.2, finishedAt: 3.6)
    #expect(approx(report.firstWord, 0.5))
    #expect(report.confirmLatencies.count == 2)
    #expect(approx(report.confirmLatencies[0], 0.5))
    #expect(approx(report.confirmLatencies[1], 0.5))
    #expect(approx(report.stopToFinal, 0.4))
}

@Test func latencyWithNoTextHasNoFirstWord() {
    let report = LatencyCalculator.compute(events: [], speechOnset: 0, audioDuration: 1, finishedAt: 1.2)
    #expect(report.firstWord == nil)
    #expect(report.confirmLatencies.isEmpty)
}

@Test func percentilesInterpolate() {
    #expect(approx(Stats.percentile([4, 1, 3, 2], 50), 2.5))
    #expect(approx(Stats.percentile([4, 1, 3, 2], 90), 3.7))
    #expect(approx(Stats.percentile([4, 1, 3, 2], 0), 1))
    #expect(approx(Stats.percentile([4, 1, 3, 2], 100), 4))
    #expect(Stats.median([]) == nil)
}

@Test func finalTranscriptOrdersConfirmedBySpan() {
    let events: [RecognitionEvent] = [
        .confirmed(text: "world", span: TimeSpan(start: 1, end: 2)),
        .hypothesis(text: "ignored", audioEnd: 2),
        .confirmed(text: " hello ", span: TimeSpan(start: 0, end: 1)),
        .confirmed(text: "", span: TimeSpan(start: 2, end: 3)),
    ]
    #expect(Transcript.final(from: events) == "hello world")
}

@Test func recorderTimestampsAreMonotonic() {
    let recorder = EventRecorder()
    recorder.record(.hypothesis(text: "a", audioEnd: 0))
    recorder.record(.hypothesis(text: "b", audioEnd: 0))
    let timed = recorder.timedEvents
    #expect(timed.count == 2)
    #expect(timed[0].wallClock <= timed[1].wallClock)
    #expect(recorder.events.map(\.text) == ["a", "b"])
}

@Test func latencyIgnoresPunctuationOnlyHypotheses() {
    let events = [
        TimedEvent(wallClock: 0.8, event: .hypothesis(text: "...", audioEnd: 0.7)),
        TimedEvent(wallClock: 1.2, event: .hypothesis(text: "hi", audioEnd: 1.0)),
    ]
    let report = LatencyCalculator.compute(events: events, speechOnset: 0.5, audioDuration: 2, finishedAt: 2)
    #expect(approx(report.firstWord, 0.7))
}

@Test func latencyIgnoresTextBeforeSpeechOnset() {
    let events = [
        TimedEvent(wallClock: 0.2, event: .hypothesis(text: "noise", audioEnd: 0.2)),
        TimedEvent(wallClock: 1.0, event: .hypothesis(text: "hi", audioEnd: 0.9)),
    ]
    let report = LatencyCalculator.compute(events: events, speechOnset: 0.5, audioDuration: 2, finishedAt: 2)
    #expect(approx(report.firstWord, 0.5))
}

@Test func recorderOrderMatchesWallClockUnderConcurrency() async {
    let recorder = EventRecorder()
    await withTaskGroup(of: Void.self) { group in
        for i in 0..<200 {
            group.addTask { recorder.record(.hypothesis(text: "e\(i)", audioEnd: 0)) }
        }
    }
    let times = recorder.timedEvents.map(\.wallClock)
    #expect(times.count == 200)
    #expect(zip(times, times.dropFirst()).allSatisfy { $0 <= $1 })
}
@Test func percentileClampsOutOfRangeP() {
    #expect(approx(Stats.percentile([4, 1, 3, 2], -5), 1))
    #expect(approx(Stats.percentile([4, 1, 3, 2], 150), 4))
}

