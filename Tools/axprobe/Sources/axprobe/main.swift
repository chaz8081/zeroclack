import AppKit
import ApplicationServices

setvbuf(stdout, nil, _IOLBF, 0)
let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
print("AXProbe start. sandboxed=\(sandboxed)")
let promptOptions = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
print("AXIsProcessTrustedWithOptions: \(AXIsProcessTrustedWithOptions(promptOptions))")

for round in 1...5 {
    print("\nRound \(round)/5: focus a text field in the target app. Probing in 6 s…")
    Thread.sleep(forTimeInterval: 6)
    print("Frontmost app: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")

    let system = AXUIElementCreateSystemWide()
    var focused: CFTypeRef?
    let copyError = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused)
    print("  copy focused element: \(describe(copyError))")
    if copyError == .success, let focused {
        let setError = AXUIElementSetAttributeValue(
            focused as! AXUIElement, kAXSelectedTextAttribute as CFString, "[zclack AX \(round)] " as CFString)
        print("  AX set selected text: \(describe(setError))")
    }
    Thread.sleep(forTimeInterval: 0.5)
    pasteProbe("[zclack paste \(round)] ")
    print("  ⌘V posted. Check the target app for '[zclack AX \(round)]' and '[zclack paste \(round)]'.")
}
print("\nAXProbe done.")

func describe(_ error: AXError) -> String {
    error == .success ? "success" : "error \(error.rawValue)"
}

func pasteProbe(_ text: String) {
    let pasteboard = NSPasteboard.general
    let saved = pasteboard.string(forType: .string)
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)

    let source = CGEventSource(stateID: .combinedSessionState)
    let vKey: CGKeyCode = 0x09
    let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
    down?.flags = .maskCommand
    let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
    up?.flags = .maskCommand
    down?.post(tap: .cghidEventTap)
    up?.post(tap: .cghidEventTap)

    Thread.sleep(forTimeInterval: 0.3)
    pasteboard.clearContents()
    if let saved { pasteboard.setString(saved, forType: .string) }
}
