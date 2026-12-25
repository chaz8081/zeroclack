import AppleSpeechEngine
import FluidAudioEngine
import Foundation
import SpikeKit
import ZclackAudio
import ZclackCore

/// Readers talking at once behind the speaker.
private let talkerCount = 6

/// `zclack-spike voices`: what the app would paste for each voice, without noise and with other
/// readers talking in the background (`--snr`). Uses the app's own session code, like `pauses`.
@MainActor
func voicesEval(sets names: [String], snrs: [Double], chain: Int, tail: TimeInterval, seed: UInt64) async throws {
    let pass1 = AppleStreamingRecognizer()
    let detector = SileroUtteranceDetector(modelRoot: Paths.modelsRoot)
    let pass2 = ParakeetSegmentRecognizer(modelRoot: Paths.modelsRoot)
    try await pass1.prepare()
    try await detector.prepare()
    try await pass2.prepare()
    let onset = SpeechOnsetDetector(modelRoot: Paths.modelsRoot)
    let levels: [Double?] = [nil] + snrs
    let speakers = snrs.isEmpty ? [] : try await backgroundSpeakers(onset: onset)
    var table: [(set: String, rows: [VoiceRow])] = []

    for name in names {
        let set = try FixtureSet.load(name)
        let dictations = stride(from: 0, to: set.items.count, by: chain)
            .map { Array(set.items[$0..<min($0 + chain, set.items.count)]) }
        var rows: [VoiceRow] = []
        var turnedDown = 0
        for dictation in dictations {
            var samples: [Float] = []
            var speaking: [Range<Int>] = []
            for item in dictation {
                let recorded = try AudioFileLoader.loadPipelineSamples(url: set.audioURL(item))
                guard let span = try await onset.speechSpan(recorded) else {
                    print("WARN \(item.id): no speech detected, skipped")
                    continue
                }
                let start = Int(span.start * Double(AudioChunk.sampleRate))
                let end = Int(span.end * Double(AudioChunk.sampleRate))
                speaking.append(samples.count + start..<samples.count + end)
                samples += recorded
            }
            samples += [Float](repeating: 0, count: Int(tail * Double(AudioChunk.sampleRate)))

            let id = dictation.map(\.id).joined(separator: "+")
            let own = Set(dictation.map { reader(of: $0.id, set: name) })
            var numbers = SeededNumbers(name: id, seed: seed)
            var talkers = speakers.filter { !own.contains($0.reader) }
            talkers.shuffle(using: &numbers)
            talkers = Array(talkers.prefix(talkerCount))
            // One babble for all levels, only louder or quieter.
            let babble = talkers.isEmpty
                ? [] : NoiseMix.babble(of: talkers.map(\.samples), length: samples.count, numbers: &numbers)

            for snr in levels {
                var heard = samples
                if let snr {
                    let mix = NoiseMix.mix(samples, noise: babble, snr: snr, speaking: speaking)
                    heard = mix.samples
                    if mix.scale < 1 { turnedDown += 1 }
                }
                guard let run = await dictate(
                    heard, base: DictationPipeline(pass1: pass1, refinement: .init(detector: detector, pass2: pass2)),
                    cleanup: CleanupPipeline(rules: true, model: nil), realtime: false)
                else { continue }
                rows.append(VoiceRow(
                    id: id, reader: own.sorted().joined(separator: "+"), snr: snr,
                    reference: dictation.map(\.reference).joined(separator: " "),
                    pasted: run.result.text, parakeet: run.recognizer.parakeetText(), apple: run.recognizer.appleText(),
                    cuts: try await cuts(in: heard, detector: detector),
                    backgroundReaders: talkers.map(\.reader), background: talkers.flatMap(\.references)))
            }
        }
        try write(rows, set: name, chain: chain)
        report(rows, set: name, levels: levels, chain: chain, turnedDown: turnedDown)
        table.append((name, rows))
    }

    print("\n## Each voice\n")
    print("| Voice | Dictations | " + levels.map { "WER \(label($0))" }.joined(separator: " | ") + " |")
    print("|---|---|" + String(repeating: "---|", count: levels.count))
    for (name, rows) in table {
        let cells = levels.map { snr in VoiceScores.percent(VoiceScores.total(rows.filter { $0.snr == snr })) }
        print("| \(name) | \(rows.count / levels.count) | " + cells.joined(separator: " | ") + " |")
    }
}

/// The reader of a LibriSpeech clip is the first part of its name. Any other set is one voice.
private func reader(of id: String, set: String) -> String {
    set == "librispeech" ? String(id.prefix { $0 != "-" }) : set
}

private func label(_ snr: Double?) -> String {
    snr.map { String(format: "%g dB", $0) } ?? "no noise"
}

/// The LibriSpeech readers, each with their clips one after the other, silence at the ends cut off.
private func backgroundSpeakers(
    onset: SpeechOnsetDetector
) async throws -> [(reader: String, samples: [Float], references: [String])] {
    let set = try FixtureSet.load("librispeech")
    var speakers: [String: (samples: [Float], references: [String])] = [:]
    for item in set.items {
        let samples = try AudioFileLoader.loadPipelineSamples(url: set.audioURL(item))
        guard let span = try await onset.speechSpan(samples) else { continue }
        let start = Int(span.start * Double(AudioChunk.sampleRate))
        let end = min(samples.count, Int(span.end * Double(AudioChunk.sampleRate)))
        speakers[reader(of: item.id, set: "librispeech"), default: ([], [])].samples += samples[start..<end]
        speakers[reader(of: item.id, set: "librispeech"), default: ([], [])].references.append(item.reference)
    }
    return speakers.keys.sorted().map { ($0, speakers[$0]!.samples, speakers[$0]!.references) }
}

private func cuts(in samples: [Float], detector: SileroUtteranceDetector) async throws -> Int {
    var boundaries: [UtteranceBoundary] = []
    for chunk in AudioChunk.split(samples) { boundaries += try await detector.process(chunk) }
    boundaries += await detector.flush()
    return boundaries.count { if case .speechEnd = $0 { true } else { false } }
}

/// Only the LibriSpeech texts are public, so only they go into the repository. Text made from a
/// recorded voice stays under build/, which git ignores.
private func write(_ rows: [VoiceRow], set: String, chain: Int) throws {
    let directory = set == "librispeech" ? Paths.results : Paths.repoRoot.appending(path: "build/voices")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let file = directory.appending(path: "voices__\(set)\(chain > 1 ? "__chain\(chain)" : "").json")
    try encoder.encode(rows).write(to: file, options: .atomic)
    print("Wrote \(file.path)")
}

private func report(_ rows: [VoiceRow], set: String, levels: [Double?], chain: Int, turnedDown: Int) {
    print("\n## \(set)\(chain > 1 ? ", \(chain) in a row" : "")\n")
    print("| Noise | Pasted | Parakeet alone | Apple alone | Wrong / missing / added | Background words | Utterance ends | No text |")
    print("|---|---|---|---|---|---|---|---|")
    for snr in levels {
        let level = rows.filter { $0.snr == snr }
        let pasted = VoiceScores.total(level)
        // Without noise there is no background: score it against the one of the noisy runs,
        // which shows what chance gives.
        let borrowed = level.map {
            VoiceScores.backgroundWords(in: $0.pasted, reference: $0.reference, background: $0.background).count
        }
        print("| \(label(snr)) | \(VoiceScores.percent(pasted)) | \(VoiceScores.percent(VoiceScores.total(level, \.parakeet))) "
            + "| \(VoiceScores.percent(VoiceScores.total(level, \.apple))) "
            + "| \(pasted.substitutions) / \(pasted.deletions) / \(pasted.insertions) "
            + "| \(borrowed.reduce(0, +)) in \(borrowed.count { $0 > 0 }) "
            + "| \(level.reduce(0) { $0 + $1.cuts }) | \(level.count { $0.pasted.isEmpty }) |")
    }
    if turnedDown > 0 { print("\n\(turnedDown) mixes were turned down to stay below full scale.") }

    guard set == "librispeech", chain == 1 else { return }
    for snr in levels {
        let readers = VoiceScores.byReader(rows.filter { $0.snr == snr })
        print("\nReaders, \(label(snr)): \(readers.count), median WER "
            + String(format: "%.2f%%", VoiceScores.median(readers.map(\.result.rate)) * 100)
            + ", \(readers.count { $0.result.errors == 0 }) without errors, "
            + "\(readers.count { $0.result.rate > 0.05 }) above 5%, \(readers.count { $0.result.rate > 0.2 }) above 20%")
        for entry in readers.prefix(8) {
            print("  \(entry.reader): \(entry.clips) clip(s), \(VoiceScores.percent(entry.result))")
        }
    }
}
