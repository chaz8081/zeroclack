import Foundation

/// One block of a markdown document: a paragraph, heading, code block or table cell,
/// with the lists, quotes and tables around it.
struct MarkdownBlock: Equatable {
    struct Inline: Equatable {
        var text: String
        var style: InlinePresentationIntent = []
        var link: URL?
    }

    /// Outermost first, ending with the block itself. Empty for a block of raw HTML.
    var path: [PresentationIntent.IntentType]
    var inlines: [Inline]

    var text: String { inlines.map(\.text).joined() }
    var kind: PresentationIntent.Kind? { path.last?.kind }

    /// Splits markdown into blocks with Foundation's parser.
    static func parse(_ markdown: String) throws -> [MarkdownBlock] {
        let parsed = try AttributedString(markdown: markdown, options: .init(interpretedSyntax: .full))
        var blocks: [MarkdownBlock] = []
        for run in parsed.runs {
            let path: [PresentationIntent.IntentType] = run.presentationIntent?.components.reversed() ?? []
            var inline = Inline(
                text: String(parsed[run.range].characters), style: run.inlinePresentationIntent ?? [], link: run.link)
            if inline.style.contains(.softBreak) { inline.text = " " }
            // A line separator breaks the line without starting a new paragraph.
            if inline.style.contains(.lineBreak) { inline.text = "\u{2028}" }
            if !inline.style.isDisjoint(with: [.inlineHTML, .blockHTML]) { inline.text = visibleHTML(inline.text) }
            // An image without alternative text would leave nothing behind, so its path stands for it.
            if inline.text == "\u{FFFC}", let image = run.imageURL { inline.text = image.relativeString }
            if inline.text.isEmpty { continue }
            if !path.isEmpty, blocks.last?.path.last?.identity == path.last?.identity {
                blocks[blocks.count - 1].inlines.append(inline)
            } else {
                blocks.append(MarkdownBlock(path: path, inlines: [inline]))
            }
        }
        return blocks
    }

    /// HTML is shown as written, so that nothing vanishes. Comments are hidden, as on GitHub,
    /// and `<br>` breaks the line.
    private static func visibleHTML(_ html: String) -> String {
        html.replacingOccurrences(of: "(?s)<!--.*?-->", with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\u{2028}", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
    }
}
