import Foundation

public enum HotkeyMode: String, CaseIterable, Sendable {
    case holdToTalk
    case toggle
}

/// Turns hotkey press and release into start and stop. Holding the key can repeat press
/// events; only the first counts until the release.
public struct HotkeyGesture: Sendable {
    public enum Action: Sendable, Equatable {
        case start
        case stop
    }

    public var mode: HotkeyMode
    private var isDown = false

    public init(mode: HotkeyMode) {
        self.mode = mode
    }

    public mutating func pressed(isDictating: Bool) -> Action? {
        guard !isDown else { return nil }
        isDown = true
        switch mode {
        case .holdToTalk: return isDictating ? nil : .start
        case .toggle: return isDictating ? .stop : .start
        }
    }

    public mutating func released(isDictating: Bool) -> Action? {
        guard isDown else { return nil }
        isDown = false
        return mode == .holdToTalk && isDictating ? .stop : nil
    }
}
