import AppKit

/// Lays markdown blocks out as one attributed string for a text view.
///
/// Tables, code boxes and quotes are `NSTextBlock`s, which need TextKit 1.
struct DocumentTypesetter {
    struct Page {
        var text = NSMutableAttributedString()
        var headings: [(name: String, range: NSRange)] = []
    }

    /// Marks the bullets and numbers of lists, which are not words of the source.
    static let marker = NSAttributedString.Key("dev.zclack.listMarker")

    /// The width of the column of text, which tables share among their columns.
    let width: CGFloat

    private static let bodySize: CGFloat = 13
    private static let indent: CGFloat = 24
    private static let cellPadding: CGFloat = 5

    func page(_ blocks: [MarkdownBlock]) -> Page {
        var builder = Builder()
        var index = 0
        while index < blocks.count {
            if let table = blocks[index].path.first(where: \.isTable) {
                let cells = blocks[index...].prefix { $0.path.contains { $0.identity == table.identity } }
                add(table, cells: Array(cells), to: &builder)
                index += cells.count
            } else {
                add(blocks[index], next: index + 1 < blocks.count ? blocks[index + 1] : nil, to: &builder)
                index += 1
            }
        }
        return builder.page
    }

    /// The raw text, for a document that can't be parsed.
    static func plain(_ text: String) -> Page {
        Page(text: NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: bodySize, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ]))
    }

    private struct Builder {
        var page = Page()
        var anchors = HeadingAnchors()
        /// Lists and text blocks are shared by the paragraphs inside them.
        var lists: [Int: NSTextList] = [:]
        var boxes: [Int: NSTextBlock] = [:]
        var startedItems: Set<Int> = []
    }

    /// The lists and quotes around a block.
    private struct Surroundings {
        var lists: [NSTextList] = []
        var boxes: [NSTextBlock] = []
        var item: PresentationIntent.IntentType?
        var ordinal = 1
        var inQuote = false
        var indent: CGFloat { CGFloat(lists.count) * DocumentTypesetter.indent }
    }

    private func surroundings(of block: MarkdownBlock, in builder: inout Builder) -> Surroundings {
        var result = Surroundings()
        var list: PresentationIntent.IntentType?
        for component in block.path {
            switch component.kind {
            case .orderedList, .unorderedList:
                list = component
            case .listItem(let ordinal):
                guard let list else { continue }
                let textList = builder.lists[list.identity] ?? NSTextList(
                    markerFormat: list.kind == .orderedList ? .decimal : result.lists.isEmpty ? .disc : .circle,
                    options: 0)
                builder.lists[list.identity] = textList
                result.lists.append(textList)
                result.item = component
                result.ordinal = ordinal
            case .blockQuote:
                let box = builder.boxes[component.identity] ?? Self.quoteBox(indent: result.indent)
                builder.boxes[component.identity] = box
                result.boxes.append(box)
                result.inQuote = true
            default:
                break
            }
        }
        return result
    }

    private func add(_ block: MarkdownBlock, next: MarkdownBlock?, to builder: inout Builder) {
        var around = surroundings(of: block, in: &builder)
        let style = NSMutableParagraphStyle()
        style.textLists = around.lists
        style.lineSpacing = 2
        // Items of one list sit close together; anything else gets a paragraph's space.
        let sameList = block.path.first(where: \.isList).map { list in
            next?.path.contains { $0.identity == list.identity } == true
        } ?? false
        style.paragraphSpacing = sameList ? 4 : 10
        style.headIndent = around.indent
        style.firstLineHeadIndent = around.indent
        let color: NSColor = around.inQuote ? .secondaryLabelColor : .labelColor
        var font = NSFont.systemFont(ofSize: Self.bodySize)
        var inlines = block.inlines

        switch block.kind {
        case .header(let level):
            font = Self.headingFont(level)
            style.headerLevel = level
            style.paragraphSpacingBefore = builder.page.text.length == 0 ? 0 : level <= 2 ? 14 : 8
            style.paragraphSpacing = level == 1 ? 12 : 8
        case .codeBlock:
            addCode(block.text, around: around, to: &builder)
            return
        case .thematicBreak:
            let rule = NSTextBlock()
            rule.setValue(100, type: .percentageValueType, for: .width)
            rule.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
            rule.setWidth(10, type: .absoluteValueType, for: .margin, edge: .maxY)
            rule.setBorderColor(.separatorColor, for: .minY)
            around.boxes.append(rule)
            font = .systemFont(ofSize: 2)
            style.paragraphSpacing = 0
            inlines = [.init(text: " ")]
        default:
            break
        }
        style.textBlocks = around.boxes

        let start = builder.page.text.length
        let paragraph = NSMutableAttributedString()
        if let item = around.item, let list = around.lists.last {
            // Only the first paragraph of an item carries its marker.
            if builder.startedItems.insert(item.identity).inserted {
                style.firstLineHeadIndent = around.indent - Self.indent
                style.tabStops = [
                    NSTextTab(textAlignment: .right, location: around.indent - 7),
                    NSTextTab(textAlignment: .left, location: around.indent),
                ]
                let number = list.marker(forItemNumber: around.ordinal)
                let marker = list.markerFormat == .decimal ? number + "." : number
                paragraph.append(NSAttributedString(string: "\t\(marker)\t", attributes: [
                    .font: font, .foregroundColor: NSColor.secondaryLabelColor, Self.marker: true,
                ]))
            }
        }
        paragraph.append(text(inlines, font: font, color: color))
        paragraph.append(NSAttributedString(string: "\n", attributes: [.font: font]))
        paragraph.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: paragraph.length))
        builder.page.text.append(paragraph)
        if case .header = block.kind {
            let range = NSRange(location: start, length: paragraph.length - 1)
            builder.page.headings.append((builder.anchors.name(for: block.text), range))
        }
    }

    private func addCode(_ code: String, around: Surroundings, to builder: inout Builder) {
        let box = NSTextBlock()
        box.backgroundColor = .quaternarySystemFill
        box.setValue(100, type: .percentageValueType, for: .width)
        box.setWidth(10, type: .absoluteValueType, for: .padding)
        // A background also covers its block's own margins, so the space around it is another block's.
        let space = NSTextBlock()
        space.setValue(100, type: .percentageValueType, for: .width)
        space.setWidth(around.indent, type: .absoluteValueType, for: .margin, edge: .minX)
        space.setWidth(10, type: .absoluteValueType, for: .margin, edge: .maxY)
        let style = NSMutableParagraphStyle()
        style.textLists = around.lists
        style.textBlocks = around.boxes + [space, box]
        // Long lines wrap, so that none runs out of the page.
        style.lineBreakMode = .byCharWrapping
        let lines = code.hasSuffix("\n") ? code : code + "\n"
        builder.page.text.append(NSAttributedString(string: lines, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: Self.bodySize - 1, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ]))
    }

    private func add(_ table: PresentationIntent.IntentType, cells: [MarkdownBlock], to builder: inout Builder) {
        guard case .table(let columns) = table.kind else { return }
        let around = surroundings(of: cells[0], in: &builder)
        // Cells without text are missing from the parsed document, so each is placed by number.
        var rows: [Int: [Int: MarkdownBlock]] = [:]
        for cell in cells {
            var row = 0
            for component in cell.path {
                switch component.kind {
                case .tableRow(let index): row = index
                case .tableCell(let column): rows[row, default: [:]][column] = cell
                default: break
                }
            }
        }
        // Small type leaves room for words in a table with many columns.
        let size = columns.count > 4 ? Self.bodySize - 2 : Self.bodySize - 1
        let content = rows.keys.sorted().map { row in
            (0 ..< columns.count).map { column in
                text(rows[row]?[column]?.inlines ?? [], font: .systemFont(ofSize: size, weight: row == 0 ? .semibold : .regular),
                     color: around.inQuote ? .secondaryLabelColor : .labelColor)
            }
        }
        let available = width - around.indent - CGFloat(columns.count) * Self.cellPadding * 2
        let widths = TableColumns.widths(
            narrowest: (0 ..< columns.count).map { column in
                content.map { Self.longestWordWidth($0[column]) }.max() ?? 0
            },
            widest: (0 ..< columns.count).map { column in
                content.map { min(ceil($0[column].size().width) + 2, 360) }.max() ?? 0
            },
            available: available)

        let textTable = NSTextTable()
        textTable.numberOfColumns = columns.count
        textTable.collapsesBorders = true
        textTable.setWidth(around.indent, type: .absoluteValueType, for: .margin, edge: .minX)
        textTable.setWidth(16, type: .absoluteValueType, for: .margin, edge: .maxY)
        for (row, cells) in content.enumerated() {
            for (column, cell) in cells.enumerated() {
                let block = NSTextTableBlock(
                    table: textTable, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setValue(widths[column], type: .absoluteValueType, for: .width)
                block.setWidth(Self.cellPadding, type: .absoluteValueType, for: .padding)
                block.setWidth(row == 0 ? 2 : 1, type: .absoluteValueType, for: .border, edge: .maxY)
                block.setBorderColor(row == 0 ? .tertiaryLabelColor : .separatorColor, for: .maxY)
                block.verticalAlignment = .topAlignment
                let style = NSMutableParagraphStyle()
                style.textBlocks = around.boxes + [block]
                style.textLists = around.lists
                style.alignment = switch columns[column].alignment {
                case .center: .center
                case .right: .right
                default: .left
                }
                let paragraph = NSMutableAttributedString(attributedString: cell)
                paragraph.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: size)]))
                paragraph.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: paragraph.length))
                builder.page.text.append(paragraph)
            }
        }
    }

    private func text(_ inlines: [MarkdownBlock.Inline], font: NSFont, color: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for inline in inlines {
            var face = inline.style.contains(.code)
                ? NSFont.monospacedSystemFont(ofSize: font.pointSize - 1, weight: .regular) : font
            var traits = face.fontDescriptor.symbolicTraits
            if inline.style.contains(.stronglyEmphasized) { traits.insert(.bold) }
            if inline.style.contains(.emphasized) { traits.insert(.italic) }
            face = NSFont(descriptor: face.fontDescriptor.withSymbolicTraits(traits), size: face.pointSize) ?? face
            var attributes: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: color]
            if inline.style.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            // A link that would open nothing is shown as ordinary text.
            if let link = inline.link, DocumentLink.resolve(link) != .ignored { attributes[.link] = link }
            result.append(NSAttributedString(string: inline.text, attributes: attributes))
        }
        return result
    }

    private static func headingFont(_ level: Int) -> NSFont {
        switch level {
        case 1: .systemFont(ofSize: 22, weight: .bold)
        case 2: .systemFont(ofSize: 17, weight: .bold)
        case 3: .systemFont(ofSize: 14, weight: .semibold)
        default: .systemFont(ofSize: bodySize, weight: .semibold)
        }
    }

    private static func quoteBox(indent: CGFloat) -> NSTextBlock {
        let box = NSTextBlock()
        box.setValue(100, type: .percentageValueType, for: .width)
        box.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
        box.setBorderColor(.tertiaryLabelColor, for: .minX)
        box.setWidth(10, type: .absoluteValueType, for: .padding, edge: .minX)
        box.setWidth(indent, type: .absoluteValueType, for: .margin, edge: .minX)
        return box
    }

    /// What a column needs so that no ordinary word is broken. Addresses, paths, code and hashes
    /// may break, so they count for less.
    private static func longestWordWidth(_ cell: NSAttributedString) -> CGFloat {
        let string = cell.string as NSString
        var longest: CGFloat = 0
        var start = 0
        for word in cell.string.split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace) {
            let length = word.utf16.count
            if length > 0, start + length <= string.length {
                let part = cell.attributedSubstring(from: NSRange(location: start, length: length))
                let font = part.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
                let breakable = word.contains("/") || length > 32
                    || font?.fontDescriptor.symbolicTraits.contains(.monoSpace) == true
                longest = max(longest, min(ceil(part.size().width) + 2, breakable ? 86 : 140))
            }
            start += length + 1
        }
        return longest
    }
}

extension PresentationIntent.IntentType {
    fileprivate var isTable: Bool {
        if case .table = kind { true } else { false }
    }

    fileprivate var isList: Bool { kind == .orderedList || kind == .unorderedList }
}
