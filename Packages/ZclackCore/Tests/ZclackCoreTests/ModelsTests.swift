import Testing
@testable import ZclackCore

@Test func audioChunkTimesDeriveFromSampleIndex() {
    let chunk = AudioChunk(samples: Array(repeating: 0, count: 1600), startSample: 16_000)
    #expect(chunk.startTime == 1.0)
    #expect(chunk.endTime == 1.1)
}

@Test func splitProducesContiguousChunks() {
    let chunks = AudioChunk.split(Array(repeating: 0, count: 4000), chunkSize: 1600)
    #expect(chunks.map(\.startSample) == [0, 1600, 3200])
    #expect(chunks.map(\.samples.count) == [1600, 1600, 800])
}

@Test func asyncStreamOfYieldsAllChunks() async {
    let chunks = AudioChunk.split(Array(repeating: 0, count: 3200), chunkSize: 1600)
    var seen: [Int] = []
    for await chunk in AsyncStream.of(chunks) { seen.append(chunk.startSample) }
    #expect(seen == [0, 1600])
}

@Test func confirmedDowngradesToHypothesis() {
    let event = RecognitionEvent.confirmed(text: "hi", span: TimeSpan(start: 0, end: 1.5))
    #expect(event.asHypothesis == .hypothesis(text: "hi", audioEnd: 1.5))
    #expect(event.text == "hi")
}

@Test func joinedTextUsesSingleSpaces() {
    let words = [TimedWord(text: "hello", span: TimeSpan(start: 0, end: 1)),
                 TimedWord(text: "world", span: TimeSpan(start: 1, end: 2))]
    #expect(words.joinedText == "hello world")
}
