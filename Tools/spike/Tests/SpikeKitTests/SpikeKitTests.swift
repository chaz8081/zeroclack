import Foundation
import Testing
@testable import SpikeKit

private let tone = (0..<1000).map { Float(sin(Double($0) / 7)) * 0.3 }
private let talkers: [[Float]] = [
    (0..<300).map { Float(sin(Double($0) / 3)) * 0.1 },
    (0..<701).map { Float(sin(Double($0) / 11)) * 0.8 },
]

private func babble(seed: UInt64, length: Int = 1000) -> [Float] {
    var numbers = SeededNumbers(name: "clip", seed: seed)
    return NoiseMix.babble(of: talkers, length: length, numbers: &numbers)
}

@Test(arguments: [20.0, 10, 5, 0])
func mixHasTheAskedRatio(snr: Double) {
    let noise = babble(seed: 1)
    let mix = NoiseMix.mix(tone, noise: noise, snr: snr, speaking: [0..<1000])
    let added = noise.map { $0 * mix.noiseGain }
    #expect(abs(20 * log10(Double(NoiseMix.rms(tone) / NoiseMix.rms(added))) - snr) < 0.001)
}

@Test func silenceDoesNotLowerTheSpeechLevel() {
    let quiet = [Float](repeating: 0, count: 1000)
    let alone = NoiseMix.mix(tone, noise: babble(seed: 1), snr: 10, speaking: [0..<1000])
    let padded = NoiseMix.mix(tone + quiet, noise: babble(seed: 1) + babble(seed: 1), snr: 10, speaking: [0..<1000])
    #expect(abs(alone.noiseGain - padded.noiseGain) < 0.0001)
}

@Test func babbleAndMixKeepTheLength() {
    #expect(babble(seed: 1, length: 4321).count == 4321)
    #expect(NoiseMix.mix(tone, noise: babble(seed: 1), snr: 5, speaking: [0..<1000]).samples.count == 1000)
}

@Test func loudMixIsTurnedDownAndKeepsItsRatio() {
    let loud = tone.map { $0 * 3 }
    let noise = babble(seed: 1)
    let mix = NoiseMix.mix(loud, noise: noise, snr: 0, speaking: [0..<1000])
    #expect(mix.scale < 1)
    #expect(mix.samples.allSatisfy { abs($0) <= NoiseMix.ceiling + 0.00001 })
    // What is left after taking the turned-down speech away is the turned-down noise.
    for index in [0, 500, 999] {
        #expect(abs(mix.samples[index] - mix.scale * (loud[index] + mix.noiseGain * noise[index])) < 0.0001)
    }
}

@Test func sameSeedGivesTheSameNoise() {
    #expect(babble(seed: 1) == babble(seed: 1))
    #expect(babble(seed: 1) != babble(seed: 2))
}

@Test func backgroundWordsNeedTwoInARowThatTheSpeakerDidNotSay() {
    let background = ["the old mill by the river stood empty"]
    #expect(VoiceScores.backgroundWords(
        in: "send the draft by the river today", reference: "send the draft today", background: background)
        == ["by", "the", "river"])
    // A single shared word, or words the speaker said, do not count.
    #expect(VoiceScores.backgroundWords(in: "the draft", reference: "a draft", background: background) == [])
    #expect(VoiceScores.backgroundWords(in: "by the river", reference: "by the river", background: background) == [])
}

@Test func readersAreOrderedWorstFirstWithTheirClips() {
    func row(_ reader: String, _ reference: String, _ pasted: String) -> VoiceRow {
        VoiceRow(
            id: reader, reader: reader, snr: nil, reference: reference, pasted: pasted, parakeet: "", apple: "",
            cuts: 0, backgroundReaders: [], background: [])
    }
    let readers = VoiceScores.byReader([row("1", "a b", "a b"), row("2", "a b", "a c"), row("2", "d e", "d e")])
    #expect(readers.map(\.reader) == ["2", "1"])
    #expect(readers[0].clips == 2 && readers[0].result.errors == 1 && readers[0].result.referenceWords == 4)
    #expect(VoiceScores.median([3, 1, 2, 10]) == 2.5)
}

@Test func voiceLabelsAreNotNames() {
    #expect(VoiceSet.isLabel("voice-02"))
    #expect(!VoiceSet.isLabel("voice-2"))
    #expect(!VoiceSet.isLabel("maria"))
    #expect(!VoiceSet.isLabel("voice-02/.."))
}

/// Recorded voices, and text made from them, must never be committable.
@Test(arguments: [
    "Tests/fixtures/voice-02/d01.wav",
    "Tests/fixtures/voice-02/manifest.json",
    "Tests/fixtures/voice-103/d25.wav",
    "Tests/fixtures/dictation/d01.wav",
    "build/voices/voices__voice-02.json",
    "docs/spike/results/B__voice-02.json",
    "docs/spike/results/B__voice-02__fast.csv",
])
func gitIgnoresRecordedVoices(path: String) throws {
    var root = URL(filePath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    let git = Process()
    git.executableURL = URL(filePath: "/usr/bin/git")
    git.arguments = ["-C", root.path, "check-ignore", "--quiet", "--no-index", path]
    try git.run()
    git.waitUntilExit()
    #expect(git.terminationStatus == 0, "not ignored: \(path)")
}
