import Foundation
@preconcurrency import WhisperKit
import ZclackCore

public enum WhisperEngineError: Error, Equatable {
    case notPrepared
}

/// Pipeline C: re-decode a growing buffer every `stepSeconds` and confirm text with LocalAgreement-2.
/// One `run` at a time per instance.
public final class WhisperLocalAgreementRecognizer: StreamingRecognizer, @unchecked Sendable {
    private let modelFolder: URL
    private let tokenizerFolder: URL?
    private let stepSeconds: TimeInterval
    private let maxBufferSeconds: TimeInterval
    private let options = DecodingOptions(
        language: "en",
        temperatureFallbackCount: 0,
        usePrefillPrompt: true,
        skipSpecialTokens: true,
        wordTimestamps: true
    )
    private var pipe: WhisperKit?

    public init(modelFolder: URL, tokenizerFolder: URL?, stepSeconds: TimeInterval = 1.0, maxBufferSeconds: TimeInterval = 15) {
        self.modelFolder = modelFolder
        self.tokenizerFolder = tokenizerFolder
        self.stepSeconds = stepSeconds
        self.maxBufferSeconds = maxBufferSeconds
    }

    public func prepare() async throws {
        pipe = try await WhisperKit(WhisperKitConfig(
            modelFolder: modelFolder.path,
            tokenizerFolder: tokenizerFolder,
            verbose: false,
            prewarm: true,
            load: true,
            download: false
        ))
    }

    public func run(audio: AsyncStream<ZclackCore.AudioChunk>, emit: @escaping @Sendable (RecognitionEvent) -> Void) async throws {
        guard let pipe else { throw WhisperEngineError.notPrepared }
        var buffer: [Float] = []
        var bufferStart: TimeInterval = 0
        var lastDecodeEnd: TimeInterval = 0
        var agreement = LocalAgreement()

        func confirm(_ words: [TimedWord]) {
            guard let first = words.first, let last = words.last else { return }
            emit(.confirmed(text: words.joinedText, span: TimeSpan(start: first.span.start, end: last.span.end)))
        }

        for await chunk in audio {
            buffer.append(contentsOf: chunk.samples)
            let audioEnd = chunk.endTime
            guard audioEnd - lastDecodeEnd >= stepSeconds else { continue }
            lastDecodeEnd = audioEnd

            let words = try await decode(pipe, buffer, offset: bufferStart)
            if !words.isEmpty { emit(.hypothesis(text: words.joinedText, audioEnd: audioEnd)) }
            confirm(agreement.insert(words))

            if audioEnd - bufferStart > maxBufferSeconds {
                if agreement.committedEnd <= bufferStart { confirm(agreement.flush()) }
                let cut = max(bufferStart, agreement.committedEnd)
                let drop = min(buffer.count, Int(((cut - bufferStart) * Double(ZclackCore.AudioChunk.sampleRate)).rounded()))
                buffer.removeFirst(drop)
                bufferStart += Double(drop) / Double(ZclackCore.AudioChunk.sampleRate)
            }
        }
        if !buffer.isEmpty {
            confirm(agreement.insert(try await decode(pipe, buffer, offset: bufferStart)))
        }
        confirm(agreement.flush())
    }

    private func decode(_ pipe: WhisperKit, _ samples: [Float], offset: TimeInterval) async throws -> [TimedWord] {
        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        return results.flatMap(\.segments).flatMap { $0.words ?? [] }.compactMap { word in
            let text = word.word.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            return TimedWord(text: text, span: TimeSpan(start: offset + Double(word.start), end: offset + Double(word.end)))
        }
    }
}
