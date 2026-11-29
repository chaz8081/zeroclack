import Foundation

struct FixtureItem: Codable {
    let id: String
    let audio: String
    let reference: String
}

struct Prompt: Codable {
    let id: String
    let condition: String
    let text: String
}

struct FixtureSet {
    let name: String
    let directory: URL
    let items: [FixtureItem]

    static func load(_ name: String) throws -> FixtureSet {
        let directory = Paths.fixtures.appending(path: name)
        let data = try Data(contentsOf: directory.appending(path: "manifest.json"))
        return FixtureSet(name: name, directory: directory, items: try JSONDecoder().decode([FixtureItem].self, from: data))
    }

    func audioURL(_ item: FixtureItem) -> URL { directory.appending(path: item.audio) }
}

func writeManifest(_ items: [FixtureItem], to directory: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(items).write(to: directory.appending(path: "manifest.json"))
}
