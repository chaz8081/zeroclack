import Foundation

/// What a click on a link in a bundled document does. zclack itself never goes online:
/// a web address is handed to the user's browser.
enum DocumentLink: Equatable {
    /// Open in the browser.
    case web(URL)
    /// Jump to a heading of the same document.
    case anchor(String)
    /// Nothing opens.
    case ignored

    static let repository = "https://github.com/chaz8081/zeroclack/blob/main/"

    static func resolve(_ url: URL) -> DocumentLink {
        let written = url.relativeString
        if written.hasPrefix("#") {
            let fragment = String(written.dropFirst())
            return .anchor((fragment.removingPercentEncoding ?? fragment).lowercased())
        }
        if let scheme = url.scheme {
            return scheme.lowercased() == "https" && url.host()?.isEmpty == false ? .web(url) : .ignored
        }
        // No scheme: a file of the repository. "//host" is a web address without one.
        guard !written.hasPrefix("//") else { return .ignored }
        var path = Substring(written)
        while path.hasPrefix("./") || path.hasPrefix("/") { path = path.drop { $0 != "/" }.dropFirst() }
        let file = path.prefix { $0 != "#" && $0 != "?" }
        // Stepping out of a folder could lead anywhere on GitHub.
        let decoded = String(file).removingPercentEncoding ?? String(file)
        guard !file.isEmpty, !decoded.split(separator: "/").contains(".."),
              let web = URL(string: repository + path) else { return .ignored }
        return .web(web)
    }
}

/// The names GitHub gives headings, so that `[text](#name)` works here as it does there.
struct HeadingAnchors {
    private var used: Set<String> = []

    static func slug(_ heading: String) -> String {
        heading.lowercased()
            .replacingOccurrences(of: "[^\\p{L}\\p{M}\\p{N}\\p{Pc} -]", with: "", options: .regularExpression)
            .replacingOccurrences(of: " ", with: "-")
    }

    /// A repeated heading gets "-1", "-2" and so on.
    mutating func name(for heading: String) -> String {
        let slug = Self.slug(heading)
        var name = slug
        var number = 0
        while used.contains(name) {
            number += 1
            name = "\(slug)-\(number)"
        }
        used.insert(name)
        return name
    }
}
