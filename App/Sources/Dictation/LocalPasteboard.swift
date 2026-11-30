import AppKit

extension NSPasteboard {
    /// Replaces the contents with `items`, kept to this Mac: `.currentHostOnly` keeps them out of
    /// Universal Clipboard, so dictated text never reaches the user's other devices. With no
    /// items, clears the pasteboard. Returns the new change count.
    ///
    /// The only way zclack writes a pasteboard; `Tools/ci/check-privacy.sh` fails on any other
    /// pasteboard write in App/Sources.
    @discardableResult
    func writeLocal(_ items: [NSPasteboardItem]) -> Int {
        prepareForNewContents(with: .currentHostOnly)
        if !items.isEmpty { writeObjects(items) }
        return changeCount
    }

    /// Replaces the contents with plain text, kept to this Mac.
    @discardableResult
    func writeLocal(string: String) -> Int {
        let item = NSPasteboardItem()
        item.setString(string, forType: .string)
        return writeLocal([item])
    }
}
