# Could zclack insert text as an input method?

Research for [ADR-033](../../../DECISIONS.md#adr-033-not-inserting-text-as-an-input-method-for-now), 2026-12-24. Nothing was installed, registered or switched on, and no input method was run.

Each point is marked **Read** (seen in a primary source), **Concluded** (inferred from it) or **Untried**.

Sources opened:

- [yappy](https://github.com/rarecreaturesllc/yappy) (MIT), commit `ae15cbb`: README, `Info.plist`, `yappy.entitlements`, `build.sh`, and parts of `Sources/Insertion.swift`, `Sources/App.swift`, `InputBridge/InputBridge.m` and `Uninstaller/main.swift`. No code was copied.
- macOS 27.3 SDK: `IMKInputController.h`, `TextInputSources.h`, `CarbonEventsCore.h`.
- macOS 27.2.1 on this Mac: the English strings of the Keyboard settings extension.
- Apple: [InputMethodKit](https://developer.apple.com/documentation/inputmethodkit), [IMKServer](https://developer.apple.com/documentation/inputmethodkit/imkserver), [App Groups entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.application-groups), [TN2150](https://developer.apple.com/library/archive/technotes/tn2150/_index.html) (says nothing about input methods).
- A developer forum report without an answer: [sandbox and switching input sources](https://developer.apple.com/forums/thread/791960).

Not checked: what macOS 27.3 changed about the paste permission. That is taken from the owner's question.

## What it takes

- **Read:** an input method is an app in `~/Library/Input Methods` or `/Library/Input Methods`. It creates an `IMKServer` under the name in its `Info.plist`. `TISRegisterInputSource` registers it and `TISEnableInputSource` enables it.
- **Read (yappy):** the user approves a macOS prompt or adds it under Keyboard > Text Input > Edit, sometimes only after signing out and in. After an update, an open editor may hold the old connection until it is relaunched. Uninstalling selects a keyboard layout, disables the source, quits the app and moves it to the Trash.
- **Read (yappy):** to get a text field to talk to it, yappy selects its own input source for a moment, inserts with `insertText:replacementRange:`, and selects the user's source again. The user's usual keyboard stays selected otherwise. It does not insert while another composition is open.
- **Concluded:** someone with another layout or input method sees it switch and switch back at insertion. **Untried:** what that does to a half-typed word, and how long it takes to be ready. yappy's waits run from 12 to 330 ms.
- **Read:** yappy is one program: the whole app is the input method, so nothing has to be handed over. Its bundle id contains `.inputmethod.`.
- **Concluded:** zclack has two designs.
  - zclack becomes the input method. It stays one program. It moves folders and probably needs a new bundle id, which means a new sandbox container (history, settings, imported models) and new permissions. The whole app is then what macOS warns about. I found no Apple document saying the id is required.
  - A small second program is the input method. It has no microphone and is easy to audit. zclack hands it the text over XPC or a Mach service. Between sandboxed programs that needs an App Group (a new entitlement in both, with a name tied to a developer team) or a temporary exception. The installer (ADR-017) would copy it, and the privacy checks would have to cover it.

## The sandbox

**Read**, from yappy's entitlements:

| Entitlement | What it is for (**Concluded**) |
|---|---|
| `temporary-exception.mach-register.global-name`, the connection name | the input method's server. Needed |
| `temporary-exception.mach-lookup.local-name`, `com.apple.tsm.portname` | probably so that selecting the source takes effect from the sandbox |
| `temporary-exception.shared-preference.read-write`, `com.apple.TextInputMenu` | hiding the Input menu. Not needed |
| `temporary-exception.mach-lookup.global-name`, `-spks` and `-spki` | the Sparkle updater. Not needed |
| `network.client` | model download and update checks. Not needed |

So an input method needs no network permission, and macOS would still block its connections. It does need at least one temporary exception. zclack allows none today (`Tools/ci/check-privacy.sh`). The forum report says a sandboxed app's switch of input source returned success without taking effect until the field was clicked again. **Untried:** which exceptions are the minimum.

## The typing promise

- **Read:** Keyboard settings has this warning: "The developer can access anything you type with this input source." A second form of it goes on to name credit card numbers and home addresses. **Untried:** which appears when.
- **Read:** `recognizedEvents:` tells a client which events the input method wants. The default is key down. yappy asks for key down only while its recorder is waiting, and then handles typing.
- **Concluded:** zclack could return 0 and have no event handlers. A source check and a unit test could hold it to that, as checks do for iCloud sync. They would prove what zclack's code asks for, not what macOS sends. I found nothing that lets a declaration change the warning.
- **Untried:** whether any event reaches an input method that returns 0.

## Where it works

| Place | What is known |
|---|---|
| Password fields | **Read:** yappy refuses to insert while secure input is on, as zclack does today. **Untried:** whether macOS would let a third-party input method be selected there |
| Safari and browsers | **Read (yappy):** works in many fields, but the address bar may not connect |
| Electron apps | **Read (yappy):** some editors do not connect. With Accessibility granted it reaches them another way |
| Custom controls, open compositions | **Read (yappy):** may not accept insertion |
| Terminal, remote desktops | **Untried.** yappy's README says nothing |

yappy reads the text back after inserting, because an accepted call does not show that the text arrived. Unlike a paste, an input method can read a little around the cursor, which could replace the trial joining of ADR-019. That is also more access than zclack has today.

## What it would replace

**Concluded:** not the paste permission. It would save the permission for someone whose apps all connect. Everyone else still needs ⌘V, or presses it themselves in copy-only mode. yappy, which never pastes, adds an optional Accessibility helper outside the sandbox. zclack would have to keep both ways.

## The trial, if it comes to that

A throwaway input method outside this repository's app, with its own bundle id, that inserts a fixed sentence. Sandboxed, no network, starting with only the `mach-register` exception. The owner installs it in a spare macOS account and records:

1. The warning shown, the steps, and whether sign-out was needed.
2. Whether the sentence arrives in Terminal, Safari (page and address bar), Chrome, Slack, VS Code, a remote desktop and a password field.
3. A count of events received when it returns 0 and the owner types.
4. What happens to a half-typed word with a second input method, and how long switching takes.
5. Which further exceptions it needed, and what uninstalling leaves behind.
