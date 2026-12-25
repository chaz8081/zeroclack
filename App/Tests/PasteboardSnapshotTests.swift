import AppKit
import Testing
import ZclackCore
@testable import Zclack

@MainActor
@Suite struct PasteboardSnapshotTests {
    private typealias Form = PasteboardSnapshot.Form
    private let pasteboard = NSPasteboard(name: NSPasteboard.Name("dev.zclack.tests.\(UUID().uuidString)"))
    private let data = Form.data(Data([1]))

    private func assemble(_ forms: [[Form]]) -> PasteboardSnapshot {
        PasteboardSnapshot.assemble(types: forms.map { Array([.string, .png, .pdf].prefix($0.count)) }, forms: forms)
    }

    @Test func everythingReadComesBack() {
        let snapshot = assemble([[data, data], [data]])
        #expect(snapshot.items.map(\.count) == [2, 1])
        #expect(snapshot.loss == nil)
        #expect(assemble([]).loss == nil)
    }

    @Test func aTypeWithoutDataIsNoLoss() {
        let snapshot = assemble([[data, .empty], [.empty]])
        #expect(snapshot.items.map(\.count) == [1])
        #expect(snapshot.loss == nil)
    }

    @Test func aMissingTypeMakesItPartial() {
        #expect(assemble([[data, .unread]]).loss == ClipboardLoss(reason: .tooSlow, isPartial: true))
        #expect(assemble([[data, .tooBig]]).loss == ClipboardLoss(reason: .tooBig, isPartial: true))
        // Slow is the reason worth naming: it can go better the next time.
        #expect(assemble([[data, .unread], [data, .tooBig]]).loss == ClipboardLoss(reason: .tooSlow, isPartial: true))
        #expect(assemble([[data, .tooBig], [data, .unread]]).loss == ClipboardLoss(reason: .tooSlow, isPartial: true))
        #expect(assemble([[data, .unread]]).items.map(\.count) == [1])
    }

    /// Of ten copied files, nine would be pasted, and nobody would notice.
    @Test func nothingComesBackIfAnItemIsMissing() {
        for (missing, reason) in [(Form.unread, ClipboardLoss.Reason.tooSlow), (.tooBig, .tooBig)] {
            let snapshot = assemble([[data], [missing, .empty]])
            #expect(snapshot.items.isEmpty)
            #expect(snapshot.loss == ClipboardLoss(reason: reason, isPartial: false))
        }
    }

    @Test func theMostUsefulTypeOfEveryItemIsReadFirst() {
        let order = PasteboardReader.order([[.png, .string], [], [.string, .fileURL], [.pdf, .png]])
        #expect(order.map(\.item) == [0, 2, 3, 0, 2, 3])
        #expect(order.map(\.type) == [1, 1, 0, 0, 0, 1])
    }

    @Test func aSnapshotTakesNoLongerThanAsked() async {
        let owner = SlowOwner(delay: 2)
        pasteboard.writeLocal([owner.item([.png])])
        let reader = PasteboardReader(pasteboard, limits: .init(time: .seconds(60)), mayRead: true)
        let clock = ContinuousClock()
        let start = clock.now
        let snapshot = await reader.snapshot(within: .milliseconds(50))
        #expect(clock.now - start < .seconds(1.5))
        #expect(snapshot.loss == ClipboardLoss(reason: .tooSlow, isPartial: false))
        pasteboard.releaseGlobally()
    }

    @Test func noFurtherTypeIsReadAfterTheTimeLimit() async {
        let owner = SlowOwner(delay: 0.1)
        pasteboard.writeLocal([owner.item([.string, .png, .pdf, .tiff])])
        let reader = PasteboardReader(pasteboard, limits: .init(time: .milliseconds(50)), mayRead: true)
        let snapshot = await reader.snapshot(within: .seconds(5))
        #expect(owner.asked == [.string, .png])
        #expect(snapshot.items.map(\.count) == [2])
        #expect(snapshot.loss == ClipboardLoss(reason: .tooSlow, isPartial: true))
        pasteboard.releaseGlobally()
    }

    @Test func aDiscardedReaderHoldsNothing() async {
        let owner = SlowOwner()
        pasteboard.writeLocal([owner.item([.string])])
        let reader = PasteboardReader(pasteboard, limits: .whileSpeaking, mayRead: true)
        #expect(await reader.snapshot(within: .seconds(5)).items.count == 1)
        reader.discard()
        #expect(await reader.snapshot(within: .seconds(5)).items.isEmpty)
        pasteboard.releaseGlobally()
    }

    /// Many files copied at once, each an item with several types.
    @Test func aThousandItemsAreReadInTime() async {
        pasteboard.writeLocal((0..<1000).map { n in
            let item = NSPasteboardItem()
            for type in [NSPasteboard.PasteboardType.fileURL, .string, .html] { item.setString("\(n)", forType: type) }
            return item
        })
        let clock = ContinuousClock()
        let start = clock.now
        let reader = PasteboardReader(pasteboard, limits: .whileSpeaking, mayRead: true)
        let began = clock.now - start
        let snapshot = await reader.snapshot(within: .seconds(10))
        print("TIMING 1000 items: main thread \(began), all read after \(clock.now - start)")
        #expect(snapshot.items.count == 1000)
        #expect(snapshot.loss == nil)
        pasteboard.releaseGlobally()
    }

    @Test func onlyAnOpenClipboardIsRead() {
        let open: [NSPasteboard.AccessBehavior] = [.default, .ask, .alwaysAllow, .alwaysDeny].filter(\.allowsReadingSilently)
        #expect(open == [.alwaysAllow])
        #expect(SystemInsertionEnvironment().mayRead(pasteboard)) // macOS restricts only the general pasteboard
        pasteboard.releaseGlobally()
    }
}
