import Foundation

struct ModelManifest: Codable {
    var parakeet: String
    var vad: String
    var whisperTurbo: String
    var whisperSmall: String
    var whisperTokenizers: String

    static var url: URL { Paths.modelsRoot.appending(path: "models.json") }

    static func load() throws -> ModelManifest {
        guard let data = try? Data(contentsOf: url) else { throw SpikeError.missingManifest }
        return try JSONDecoder().decode(ModelManifest.self, from: data)
    }

    func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.url)
    }
}
