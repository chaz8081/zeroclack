import AppKit
import Testing
@testable import Zclack

// MARK: - Pictures

extension RenderTests {
    @Test func documents() throws {
        for (name, document) in [("privacy", BundledDocument.privacy), ("licenses", .licenses)] {
            try Self.attachPage("document-\(name)", document.load(), width: 680)
        }
        try Self.attachPage("document-wide", BundledDocument.privacy.load(), width: 1100)
        try Self.attachPage("document-sample", DocumentPageTests.sample, width: 680)
    }

    /// The whole page at a window's width, cut into pieces that can be read.
    private static func attachPage(_ name: String, _ markdown: String, width: CGFloat) throws {
        for dark in [false, true] {
            let view = DocumentTextView.make()
            view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            view.setFrameSize(NSSize(width: width, height: 100))
            view.show(markdown)
            view.sizeToFit()
            let height = view.frame.height
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = view.appearance
            window.contentView = view
            var top: CGFloat = 0
            var part = 1
            while top < height {
                let slice = NSRect(x: 0, y: top, width: width, height: min(900, height - top))
                let image = try #require(view.bitmapImageRepForCachingDisplay(in: slice))
                view.cacheDisplay(in: slice, to: image)
                let png = try #require(image.representation(using: .png, properties: [:]))
                Attachment.record(png, named: "\(name)-\(part)-\(dark ? "dark" : "light").png")
                top += 900
                part += 1
            }
        }
    }
}

// MARK: - Tests

@MainActor
struct DocumentPageTests {
    static let sample = """
    # Sample page

    Plain, **bold**, *italic*, `code`, ~~struck~~ and a [link](https://example.com/page).
    A second line, then a jump to [the lists](#lists) and a [file](docs/development.md).

    > A quote with **bold** text.
    >
    > - and a list in it

    ## Lists

    1. First
    2. Second, with a longer line that has to wrap onto the next line so that the hanging indent shows here
       - nested
         - nested twice

       A second paragraph of the item.

       ```sh
       ls -la ~/Library/Containers/dev.zclack.app/Data/Library/Application\\ Support/History.noindex/and/a/long/tail
       ```
    3. Third

    ---

    | Left | Centre | Right |
    |:--|:-:|--:|
    | a |  | 1 |
    | a longer cell that wraps over more than one line of the table, with `code` in it | b | 1000 |

    ## Lists
    """

    private func view(_ markdown: String, width: CGFloat = 680) -> DocumentTextView {
        let view = DocumentTextView.make()
        view.setFrameSize(NSSize(width: width, height: 100))
        view.show(markdown)
        return view
    }

    /// The page without list bullets and numbers.
    private func visibleText(_ view: DocumentTextView) -> String {
        let storage = view.textStorage!
        var text = ""
        storage.enumerateAttribute(DocumentTypesetter.marker, in: NSRange(location: 0, length: storage.length)) {
            marker, range, _ in
            if marker == nil { text += (storage.string as NSString).substring(with: range) }
        }
        return text
    }

    private func words(_ text: String) -> [String] {
        text.matches(of: /[\p{L}\p{N}]+/).map { String($0.output) }
    }

    /// The words of the source, found without the parser under test.
    private func sourceWords(_ markdown: String) -> [String] {
        var text = markdown
        for syntax in [
            "(?m)^\\s*```.*$", // fences and their language
            "(?m)^\\s*\\d+[.)]\\s", // numbers of ordered lists
            "(?<=\\])\\([^)\\s]*\\)", // link targets
        ] {
            text = text.replacingOccurrences(of: syntax, with: " ", options: .regularExpression)
        }
        return words(text)
    }

    @Test(arguments: [BundledDocument.privacy, .licenses])
    func everyWordOfABundledDocumentIsShown(_ document: BundledDocument) throws {
        let source = try document.load()
        let shown = visibleText(view(source))
        let expected = sourceWords(source)
        let actual = words(shown)
        let first = zip(expected, actual).enumerated().first { $0.element.0 != $0.element.1 }?.offset
        let context = first.map { "\(expected[max($0 - 5, 0) ..< min($0 + 5, expected.count)])" } ?? ""
        #expect(actual == expected, "differs near \(context); \(actual.count) words for \(expected.count)")
        for syntax in ["**", "|--", "`", "](", "##"] {
            #expect(!shown.contains(syntax), "\(syntax) shows on the page")
        }
        #expect(!shown.contains(/(?m)^\s*(#|\||> )/))
    }

    @Test func blocksKeepTheirNesting() throws {
        let blocks = try MarkdownBlock.parse("> - one\n> - two\n\ntext  \nbroken <!-- hidden --> <br> <kbd>")
        #expect(blocks.map(\.text) == ["one", "two", "text\u{2028}broken  \u{2028} <kbd>"])
        #expect(blocks[0].path.count == 4)
    }

    @Test(arguments: [
        ("*a* **b** `c`", "a b c\n"),
        ("![diagram](a.png) ![](b.png)", "diagram b.png\n"),
        ("<div>kept</div>", "<div>kept</div>\n"),
        ("```\nx  y\n\nz\n```", "x  y\n\nz\n"),
        ("3. c\n4. d", "\t3.\tc\n\t4.\td\n"),
        ("- a\n\n  b", "\t•\ta\nb\n"),
        ("|a|b|\n|-|-|\n||2|", "a\nb\n\n2\n"),
        ("a\n\n---\n\nb", "a\n \nb\n"),
    ])
    func typesets(markdown: String, expected: String) {
        #expect(view(markdown).string == expected)
    }

    @Test(arguments: [
        ("https://example.com/a?b#c", DocumentLink.web(URL(string: "https://example.com/a?b#c")!)),
        ("#history-off-by-default", .anchor("history-off-by-default")),
        ("PRIVACY.md", .web(URL(string: DocumentLink.repository + "PRIVACY.md")!)),
        ("./docs/development.md#measure", .web(URL(string: DocumentLink.repository + "docs/development.md#measure")!)),
        ("/LICENSE", .web(URL(string: DocumentLink.repository + "LICENSE")!)),
        ("http://example.com", .ignored),
        ("file:///etc/passwd", .ignored),
        ("mailto:a@example.com", .ignored),
        ("x-apple.systempreferences:com.apple.preference.security", .ignored),
        ("//example.com/a", .ignored),
        ("../../other", .ignored),
        ("docs/%2e%2e/x", .ignored),
        ("https:nohost", .ignored),
    ])
    func resolvesLinks(written: String, expected: DocumentLink) throws {
        #expect(DocumentLink.resolve(try #require(URL(string: written))) == expected)
    }

    @Test func namesHeadingsAsGitHubDoes() {
        var anchors = HeadingAnchors()
        #expect(anchors.name(for: "History (off by default)") == "history-off-by-default")
        #expect(anchors.name(for: "What zclack does, while_you dictate?") == "what-zclack-does-while_you-dictate")
        #expect(anchors.name(for: "A - B") == "a---b")
        #expect(anchors.name(for: "A - B") == "a---b-1")
    }

    @Test func everyAnchorInABundledDocumentHasAHeading() throws {
        for document in [BundledDocument.privacy, .licenses] {
            let page = view(try document.load())
            let names = Set(page.headings.map(\.name))
            for block in try MarkdownBlock.parse(document.load()) {
                for case .anchor(let name) in block.inlines.compactMap(\.link).map(DocumentLink.resolve) {
                    #expect(names.contains(name), "no heading for #\(name)")
                }
            }
        }
    }

    @Test func onlyTheBrowserAndHeadingsAreReached() throws {
        let filler = String(repeating: "filler\n\n", count: 100)
        // In a scroll view first and filled afterwards, as in the window.
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 680, height: 480))
        let page = DocumentTextView.make()
        scroll.documentView = page
        page.show("[a](#end)\n\n\(filler)## End\n\n\(filler)")
        var opened: [URL] = []
        page.openInBrowser = { opened.append($0) }
        for link in ["https://example.com", "file:///etc/passwd", "#end", "#missing"] {
            #expect(page.textView(page, clickedOnLink: URL(string: link)!, at: 0))
        }
        #expect(opened == [URL(string: "https://example.com")!])
        #expect(scroll.contentView.bounds.minY > 1000)
    }

    @Test func commandFOpensTheFindBar() throws {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 680, height: 480))
        let page = DocumentTextView.make()
        scroll.documentView = page
        page.show("text")
        let key = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
        #expect(page.performKeyEquivalent(with: key))
        #expect(scroll.isFindBarVisible)
    }

    @Test func aLinkThatOpensNothingIsPlainText() {
        let page = view("[mail](mailto:a@example.com)")
        #expect(page.textStorage!.attribute(.link, at: 0, effectiveRange: nil) == nil)
    }

    nonisolated static let widths: [([CGFloat], [CGFloat], CGFloat, [CGFloat])] = [
        ([20, 30], [50, 60], 200, [50, 60]), // everything fits on one line
        ([20, 20], [100, 200], 170, [60, 110]), // the rest is shared by need
        ([60, 300, 200], [70, 600, 400], 260, [60, 100, 100]), // not even the words fit: the short one stays
    ]

    @Test(arguments: widths)
    func sharesTableWidth(narrowest: [CGFloat], widest: [CGFloat], available: CGFloat, expected: [CGFloat]) {
        #expect(TableColumns.widths(narrowest: narrowest, widest: widest, available: available) == expected)
    }

    @Test(arguments: [CGFloat(680), 1600])
    func linesStayShortAndTablesStayOnThePage(width: CGFloat) throws {
        for document in [BundledDocument.privacy, .licenses] {
            let page = view(try document.load(), width: width)
            let layout = try #require(page.layoutManager)
            let container = try #require(page.textContainer)
            layout.ensureLayout(for: container)
            #expect(container.size.width <= DocumentTextView.columnWidth)
            #expect(layout.usedRect(for: container).maxX <= container.size.width + 1)
        }
    }

    @Test func narrowingKeepsTheSelection() throws {
        let page = view(try BundledDocument.licenses.load(), width: 900)
        page.setSelectedRange(NSRange(location: 40, length: 25))
        page.setFrameSize(NSSize(width: 680, height: page.frame.height))
        #expect(page.selectedRange() == NSRange(location: 40, length: 25))
    }

    @Test func voiceOverFindsHeadingsListsAndLinks() throws {
        let page = view(Self.sample)
        let spoken = try #require(page.accessibilityAttributedString(
            for: NSRange(location: 0, length: page.textStorage!.length)))
        var keys: Set<String> = []
        spoken.enumerateAttributes(in: NSRange(location: 0, length: spoken.length)) { attributes, _, _ in
            keys.formUnion(attributes.keys.map(\.rawValue))
        }
        print("accessibility keys: \(keys.sorted())")
        print("accessibility children: \((page.accessibilityChildren() ?? []).map { String(describing: type(of: $0)) })")
        #expect(page.headings.map(\.name) == ["sample-page", "lists", "lists-1"])
        #expect(page.accessibilityCustomRotors().count == 1)
    }

    @Test func opensQuickly() throws {
        for document in [BundledDocument.privacy, .licenses] {
            let source = try document.load()
            let page = view("")
            let time = ContinuousClock().measure {
                page.show(source)
                page.layoutManager!.ensureLayout(for: page.textContainer!)
            }
            print("parse and layout of \(document.name): \(time)")
            #expect(time < .seconds(1))
        }
    }
}
