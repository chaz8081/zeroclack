import AppKit
import SwiftUI

/// A read-only page that shows a markdown document: text can be selected across
/// paragraphs and searched with ⌘F.
final class DocumentTextView: NSTextView, NSTextViewDelegate, @preconcurrency NSAccessibilityCustomRotorItemSearchDelegate {
    /// Lines longer than this are hard to read, so a wide window gets margins instead.
    static let columnWidth: CGFloat = 720
    private static let margin: CGFloat = 24

    /// Replaced by tests, which must not open a browser.
    var openInBrowser: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private(set) var headings: [(name: String, range: NSRange)] = []
    private var blocks: [MarkdownBlock] = []
    private var typesetWidth: CGFloat = 0

    static func make() -> DocumentTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: columnWidth, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let view = DocumentTextView(frame: NSRect(x: 0, y: 0, width: columnWidth, height: 0), textContainer: container)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .textBackgroundColor
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.textContainerInset = NSSize(width: margin, height: margin)
        view.delegate = view
        view.setAccessibilityCustomRotors([NSAccessibilityCustomRotor(rotorType: .heading, itemSearchDelegate: view)])
        return view
    }

    /// Shows the markdown formatted, or as it is written if it can't be parsed.
    func show(_ markdown: String) {
        do {
            blocks = try MarkdownBlock.parse(markdown)
            typeset()
        } catch {
            blocks = []
            set(DocumentTypesetter.plain(markdown))
        }
        scroll(.zero)
    }

    private var availableWidth: CGFloat {
        min(Self.columnWidth, max(bounds.width - 2 * Self.margin, 200))
    }

    private func typeset() {
        typesetWidth = availableWidth
        let padding = 2 * (textContainer?.lineFragmentPadding ?? 0)
        set(DocumentTypesetter(width: typesetWidth - padding).page(blocks))
    }

    private func set(_ page: DocumentTypesetter.Page) {
        headings = page.headings
        textStorage?.setAttributedString(page.text)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let side = max(Self.margin, ((newSize.width - Self.columnWidth) / 2).rounded(.down))
        if textContainerInset.width != side { textContainerInset = NSSize(width: side, height: Self.margin) }
        // Tables share out the column's width, so they are laid out again when it changes.
        // The characters stay the same, and so does the selection.
        if !blocks.isEmpty, availableWidth != typesetWidth {
            let selection = selectedRanges
            typeset()
            selectedRanges = selection
        }
    }

    // MARK: Links

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let url = link as? URL {
            switch DocumentLink.resolve(url) {
            case .web(let address): openInBrowser(address)
            case .anchor(let name): jump(to: name)
            case .ignored: break
            }
        }
        // Handled either way: AppKit must not open anything by itself.
        return true
    }

    /// A force click would preview a link inside zclack, which loads no pages.
    override func quickLook(with event: NSEvent) {
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        if index < (textStorage?.length ?? 0), textStorage?.attribute(.link, at: index, effectiveRange: nil) != nil {
            return
        }
        super.quickLook(with: event)
    }

    /// Scrolls a heading to the top of the window.
    func jump(to name: String) {
        guard let heading = headings.first(where: { $0.name == name }),
              let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        let glyphs = layoutManager.glyphRange(forCharacterRange: heading.range, actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        let top = rect.minY + textContainerOrigin.y - Self.margin / 2
        let bottom = max(bounds.height - visibleRect.height, 0)
        scroll(NSPoint(x: 0, y: min(max(top, 0), bottom)))
        setSelectedRange(NSRange(location: heading.range.location, length: 0))
    }

    // MARK: Find

    /// A menu bar app has no Find menu to carry these keys.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let action: NSTextFinder.Action? = switch (event.charactersIgnoringModifiers?.lowercased(), flags) {
        case ("f", .command): .showFindInterface
        case ("g", .command): .nextMatch
        case ("g", [.command, .shift]): .previousMatch
        default: nil
        }
        guard let action else { return super.performKeyEquivalent(with: event) }
        let item = NSMenuItem()
        item.tag = action.rawValue
        performTextFinderAction(item)
        return true
    }

    // MARK: VoiceOver

    /// Lets VoiceOver move from heading to heading.
    func rotor(
        _ rotor: NSAccessibilityCustomRotor, resultFor parameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        let matches = headings.filter { heading in
            let title = (string as NSString).substring(with: heading.range)
            return parameters.filterString.isEmpty || title.localizedCaseInsensitiveContains(parameters.filterString)
        }
        let current = parameters.currentItem?.targetRange.location
        let next = switch parameters.searchDirection {
        case .next: matches.first { current == nil || $0.range.location > current! }
        default: matches.last { current == nil || $0.range.location < current! }
        }
        guard let next else { return nil }
        let result = NSAccessibilityCustomRotor.ItemResult(targetElement: self)
        result.targetRange = next.range
        result.customLabel = (string as NSString).substring(with: next.range)
        return result
    }
}

/// The page in a scroll view, for SwiftUI.
struct DocumentPageView: NSViewRepresentable {
    let markdown: String

    final class Shown {
        var markdown: String?
    }

    func makeCoordinator() -> Shown { Shown() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = DocumentTextView.make()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard context.coordinator.markdown != markdown, let view = scroll.documentView as? DocumentTextView else { return }
        context.coordinator.markdown = markdown
        view.show(markdown)
    }
}
