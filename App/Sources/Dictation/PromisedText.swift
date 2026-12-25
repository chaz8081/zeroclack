import AppKit

/// Dictated text on the clipboard as a promise: macOS asks for the text when something reads it,
/// and that is how zclack learns that it was taken (ADR-027). Any program can be the reader, also a
/// clipboard manager; macOS doesn't say which one it was.
final class PromisedText: NSObject, NSPasteboardItemDataProvider {
    private let text: String
    private let onRead: @MainActor () -> Void

    /// `onRead` is called when the text is first read. macOS keeps it after that and doesn't ask again.
    init(_ text: String, onRead: @escaping @MainActor () -> Void) {
        self.text = text
        self.onRead = onRead
    }

    /// The item to put on the clipboard, with empty `markers` for clipboard managers.
    func item(markers: [NSPasteboard.PasteboardType]) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setDataProvider(self, forTypes: [.string])
        for marker in markers { item.setData(Data(), forType: marker) }
        return item
    }

    /// AppKit calls this on the main thread for other apps, also while a menu or an alert is open.
    /// When zclack's own window reads the text, it comes on the thread that reads.
    nonisolated func pasteboard(
        _ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType
    ) {
        item.setString(text, forType: type)
        let onRead = onRead
        if Thread.isMainThread {
            MainActor.assumeIsolated { onRead() }
        } else {
            Task { @MainActor in onRead() }
        }
    }
}
