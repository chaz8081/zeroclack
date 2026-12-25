# Architecture

How zclack is built, and why. This page describes the parts and rules that should outlast any single engine or screen. Exact values, wording and measurements are in the code and in [the decisions](../DECISIONS.md) it links to.

- [Principles](#principles)
- [What stays on the Mac](#what-stays-on-the-mac)
- [From speech to text](#from-speech-to-text)
- [How a dictation ends](#how-a-dictation-ends)
- [Building blocks](#building-blocks)
- [Where data lives](#where-data-lives)
- [How the promises are checked](#how-the-promises-are-checked)
- [Keeping the diagrams true](#keeping-the-diagrams-true)

## Principles

1. **Speech and text stay on the Mac.** The app has no permission to use the network, so this does not rest on trust in its code. [PRIVACY.md](../PRIVACY.md) is the promise to the user. ([ADR-004](../DECISIONS.md#adr-004-bundle-one-model-allow-user-import-no-network-entitlement), [ADR-008](../DECISIONS.md#adr-008-speech-stack-chosen-from-spike))
2. **A promise needs a check.** Each privacy promise that a script can test is tested on the built app or its source. A failed check fails the run, and the installer installs nothing. ([ADR-008](../DECISIONS.md#adr-008-speech-stack-chosen-from-spike), [ADR-017](../DECISIONS.md#adr-017-local-installer))
3. **Text is inserted once, when you stop.** Everything before that happens in zclack's own panel, never in the other app. ([ADR-002](../DECISIONS.md#adr-002-insert-final-text-once-on-stop))
4. **Each pass can only improve the text.** If a later pass is slow, missing or fails, the text of the pass before it stays. Later passes never hold up the live text. ([ADR-009](../DECISIONS.md#adr-009-dictation-core-slice), [ADR-010](../DECISIONS.md#adr-010-text-cleanup-pass-3))
5. **Engines are replaceable.** Each one sits behind an adapter, and the pipeline knows only the adapter's role. ([ADR-008](../DECISIONS.md#adr-008-speech-stack-chosen-from-spike))
6. **Permissive licenses only.** This holds for zclack's own code ([Apache 2.0](../LICENSE)) and for everything it uses. An exception needs the owner's approval and an entry in the decisions. There is one: CC-BY-4.0 for the Parakeet model. ([ADR-005](../DECISIONS.md#adr-005-approve-cc-by-40-for-nvidia-parakeet-tdt-06b-v3-weights), [ADR-022](../DECISIONS.md#adr-022-zclacks-own-code-is-under-apache-20), [register](../THIRD_PARTY_LICENSES.md))
7. **Measure, decide, write it down.** Engines and tuning are chosen by [measurements](README.md#records), and the reasons are kept. ([ADR-008](../DECISIONS.md#adr-008-speech-stack-chosen-from-spike), [ADR-013](../DECISIONS.md#adr-013-confirmation-latency-and-cross-pause-restarts))

## What stays on the Mac

The first diagram shows what runs where, and the few things that ever come in from the internet. Nothing you dictate crosses that line.

```mermaid
flowchart LR
    you(["You"])
    subgraph internet["Internet"]
        hosts["<b>Hugging Face, GitHub</b><br/>models, source code"]
        apple["<b>Apple</b><br/>speech model"]
    end
    subgraph mac["Your Mac"]
        tools["<b>Build and install tools</b><br/>not part of the app"]
        macos["<b>macOS</b><br/>on-device models"]
        subgraph sandbox["App Sandbox, no network"]
            zclack["<b>zclack</b>"]
        end
        target["<b>The app you<br/>are typing in</b>"]
    end
    hosts -->|"before zclack is built"| tools
    apple -->|"once, if you agree"| macos
    you -->|"hotkey, speech"| zclack
    tools -->|"build, check, install"| zclack
    macos <-->|"speech, text"| zclack
    zclack -->|"finished text"| target
    classDef app fill:#5B4FC9,stroke:#2F2873,color:#F6F5FF
    class zclack app
    style sandbox fill:none,stroke:#5B4FC9,stroke-width:3px
    style mac fill:none
    style internet fill:none,stroke-dasharray:6 4
```

- **zclack** has three entitlements, the permissions built into an app: Apple's App Sandbox, the microphone, and reading a folder you choose when you import a model. It has none for the network, so macOS blocks any connection it tries to make. ([ADR-008](../DECISIONS.md#adr-008-speech-stack-chosen-from-spike), [ADR-016](../DECISIONS.md#adr-016-verified-model-import))
- **macOS** runs Apple's speech recognizer and Apple Intelligence's on-device model for zclack. zclack never uses Private Cloud Compute, Apple's server-side model. ([ADR-010](../DECISIONS.md#adr-010-text-cleanup-pass-3))
- **Apple's speech model** is downloaded by macOS, not by zclack, and only after you click **Download** in setup. Once it is there, dictation works offline. ([ADR-004](../DECISIONS.md#adr-004-bundle-one-model-allow-user-import-no-network-entitlement))
- **The other speech models** are built into the app. The install script downloads them from Hugging Face once, after asking. Building fetches the source code of the libraries from GitHub. This happens in developer tools, before the app exists. ([ADR-009](../DECISIONS.md#adr-009-dictation-core-slice), [ADR-017](../DECISIONS.md#adr-017-local-installer))
- **The app you are typing in** gets the text through the clipboard and a ⌘V that zclack sends, if you gave it the paste permission in System Settings. The sandbox blocks the alternative, writing into the other app directly. ([ADR-008](../DECISIONS.md#adr-008-speech-stack-chosen-from-spike))

## From speech to text

Three passes work on the same speech, each later and more careful than the one before. The diagram follows the sound from the microphone to the pasted text. Where an engine does the work, the second line names the one used today.

```mermaid
flowchart TB
    mic["<b>Microphone</b><br/>while you dictate"]
    live["<b>Pass 1: live recognizer</b><br/>Apple SpeechAnalyzer"]
    pause["<b>Pause detector</b><br/>Silero VAD"]
    refiner["<b>Pass 2: refiner</b><br/>Parakeet"]
    rules["<b>Pass 3: rules</b>"]
    model["<b>Pass 3: model</b><br/>Apple Intelligence"]
    guard["<b>Guard</b><br/>small change, same facts"]
    transcript["<b>Transcript</b><br/>best text so far"]
    panel["<b>Panel</b>"]
    paste["<b>Final rules,<br/>then paste</b>"]
    mic --> live
    mic --> pause
    pause -->|"a stretch of speech"| refiner
    refiner --> rules
    rules --> model
    model --> guard
    live -->|"tentative words"| transcript
    guard -->|"tidier text"| transcript
    rules -->|"confirmed text"| transcript
    transcript -->|"while you speak"| panel
    transcript -->|"when you stop"| paste
    classDef accent fill:#5B4FC9,stroke:#2F2873,color:#F6F5FF
    class transcript accent
```

1. **Pass 1 is fast.** The live recognizer shows words as you speak, in gray, because they may still change.
2. **Pass 2 is accurate.** When you pause or stop, the refiner transcribes that stretch again, and its text replaces the gray words. If you go on after a pause, the refiner hears the speech on both sides of the pause together, so text already confirmed can still change. If a phrase of the earlier text gets lost in that second hearing, the texts of the two parts are used instead. Where the refiner skipped a phrase that the live recognizer heard, the live recognizer's words are put in. ([ADR-008](../DECISIONS.md#adr-008-speech-stack-chosen-from-spike), [ADR-020](../DECISIONS.md#adr-020-pass-2-hears-the-speech-around-a-pause-together), [ADR-024](../DECISIONS.md#adr-024-no-words-nobody-said-and-no-lost-sentences), [ADR-026](../DECISIONS.md#adr-026-apples-words-fill-the-phrases-parakeet-skips))
3. **Pass 3 tidies.**
   - **Rules** run as soon as a stretch arrives. They remove fillers ("um", "so yeah"), fix spacing and capitals, turn a spoken "new line" or "new paragraph" into a line break, and write spoken numbers as digits. They also drop a restart that a pause split ("I want to. / I want to say thanks.") and a word said again after a pause ("send the the report"). ([ADR-010](../DECISIONS.md#adr-010-text-cleanup-pass-3), [ADR-011](../DECISIONS.md#adr-011-spoken-numbers-as-digits), [ADR-013](../DECISIONS.md#adr-013-confirmation-latency-and-cross-pause-restarts), [ADR-021](../DECISIONS.md#adr-021-a-word-said-again-after-a-pause-is-written-once))
   - **The model** then removes false starts and restarts, if it is available and switched on. A guard accepts its text only if it changed little, added no words and kept every number, name and negation. Otherwise the rules' text stays. ([ADR-010](../DECISIONS.md#adr-010-text-cleanup-pass-3), [evaluation](records/evaluations/2026-12-01-text-cleanup.md))

When you stop, zclack waits a short, fixed time for work still running, runs the rules once more over the whole text, and pastes it.

Passes 2 and 3 are optional. Without the refiner (still loading, unavailable, or switched off in Settings), pass 1's text is the final text and only the rules tidy it. The live recognizer is the one engine zclack can't dictate without.

## How a dictation ends

The next diagram follows one dictation from start to end. It answers one question: where are your words afterwards?

```mermaid
stateDiagram-v2
    state "Copied, for you to paste" as Copied
    state "Nothing to insert" as Nothing
    state "Kept in the panel" as Kept
    [*] --> Listening: hotkey or menu
    Listening --> Finishing: you stop, or the microphone is lost
    Finishing --> Pasted: something took the text
    Finishing --> Copied: zclack can't paste
    Finishing --> Nothing: no words
    Finishing --> Kept: a password field is active, or nothing took the text
    Listening --> Nothing: recognition fails, no words
    Listening --> Kept: recognition fails, words heard
```

- **Pasted** means that something read the text after zclack sent ⌘V. That is nearly always the app in front, but macOS does not say which program it was. ([ADR-027](../DECISIONS.md#adr-027-paste-only-where-macos-allows-it-and-say-pasted-only-when-the-text-was-taken))
- **Copied** is the fallback without the paste permission, in an app that macOS doesn't let zclack paste into, or when the hotkey's keys are still held down.
- **Recognition fails while you speak:** nothing is inserted. Words already heard are kept in the panel; without any, zclack only says what went wrong.
- **Recognition fails after you stop:** the text so far is delivered like any other, and the panel says that the end may be missing. It says so too when recognition was so far behind at the stop that the last audio went unheard. ([ADR-025](../DECISIONS.md#adr-025-unpasted-text-is-not-lost-by-accident))
- **Kept in the panel** means inserting the words could be wrong (a password field is active, or recognition failed part way), or nothing took them. If something reads them within about a minute after all, the panel says "Pasted". Otherwise they stay until you copy or dismiss them. Another dictation covers them only until it is done. ([ADR-009](../DECISIONS.md#adr-009-dictation-core-slice), [ADR-025](../DECISIONS.md#adr-025-unpasted-text-is-not-lost-by-accident))
- **The microphone is lost** when it is disconnected or changed and zclack can't carry on with another. The words heard so far are delivered as after a normal stop. ([ADR-012](../DECISIONS.md#adr-012-audio-capture-robustness))
- **Nothing to insert** also covers microphone access that was switched off in System Settings: macOS then delivers silence, and zclack says so.
- **Quitting zclack** during a dictation, or with text kept in the panel, loses the words, so zclack asks first. A crash or a power cut loses them without asking. With the draft on, which is off by default, zclack offers the text again at the next launch ([ADR-029](../DECISIONS.md#adr-029-a-draft-while-you-speak-off-by-default)). The installer quits zclack without that question, but waits for you before it does. ([ADR-017](../DECISIONS.md#adr-017-local-installer))

Only one dictation runs at a time, because the engines are shared. A new one can start when the last one's work has ended.

## Building blocks

This diagram shows the parts of the code and which may use which. An arrow means "depends on". A part may also use the zclack parts further along its arrows, down to the core, and never one that points at it.

```mermaid
flowchart LR
    app["<b>App</b><br/>interface, history,<br/>paste"]
    dev["<b>Developer tools</b><br/>never in the app"]
    adapters["<b>Engine adapters</b><br/>one per engine"]
    engines["<b>Engines</b><br/>Apple, FluidAudio"]
    audio["<b>Audio</b><br/>microphone, files"]
    core["<b>Core</b><br/>pipeline, rules,<br/>guard"]
    app --> adapters
    dev --> adapters
    adapters --> engines
    adapters --> audio
    audio --> core
    classDef accent fill:#5B4FC9,stroke:#2F2873,color:#F6F5FF
    class core accent
    style dev stroke-dasharray:6 4
```

| Part | Where | Rule |
|---|---|---|
| App | `App/` | Connects the parts. Owns everything you see (panel, menu, setup, settings, history) and everything that needs macOS's permission (hotkey, paste). It runs engines only through their adapters. |
| Engine adapters | `Packages/ZclackEngines` | One package target per engine or library, so dropping one leaves nothing behind in the app. Third-party libraries are used here and nowhere else. |
| Audio | `ZclackAudio` in `Packages/ZclackCore` | Microphone capture and audio files. No recognition. |
| Core | `ZclackCore` in `Packages/ZclackCore` | The logic of all three passes and the roles the engines fill. No interface, no audio devices, no engines, no third-party code. This is why most of it is tested without a microphone, a model or a window. |
| Developer tools | `Tools/spike`, and the targets `FluidModelDownload` and `WhisperKitEngine` | The evaluation tool runs the same core and adapters as the app. zclack's own code for downloading models lives here, outside the app. FluidAudio, which is in the app, brings a downloader of its own: zclack switches it off at launch, and the sandbox would block it anyway ([ADR-007](../DECISIONS.md#adr-007-fluidaudio-contains-model-download-networking-code)). |

Inside the app, `AppModel` runs dictations and connects the parts. What a part does on its own is in its own model: `HotkeyModel` (the shortcut and what a press means), `PanelModel` (what the panel shows, and the text that was not pasted), `SetupModel` (guided setup and the restart) and `DictationOptions` (the switches for recognition and cleanup). They ask macOS through `SystemCalls`, which tests replace.

The package files (`Package.swift`) and `project.yml` set these directions. The privacy check fails if the app depends on any package product besides the five it needs, or if developer-only code reaches its release build. [Development](development.md#repository-layout) lists the folders.

## Where data lives

| Data | Where | Until |
|---|---|---|
| Audio of a dictation | Memory | The dictation is done |
| Text of the last dictation | Memory | A later dictation has words, or zclack quits |
| Text kept in the panel | Memory | You copy or dismiss it, or zclack quits |
| Text being pasted | Clipboard, kept to this Mac | A second after something read it, when zclack puts the earlier contents back. A copied password, or anything else its app marked as temporary, is not put back: zclack clears the clipboard instead. If nothing reads the text, it stays there |
| What you had on the clipboard, to put it back | Memory, from the start of a dictation | It is back or given up, or the dictation ends without a paste |
| Text you paste yourself (copied) | Clipboard, kept to this Mac | Something else is copied |
| How the last paste ended, in which app and when, and counts of keys and clicks (a trial, off by default) | Memory | The next paste, or zclack quits |
| Draft: the text being spoken and unpasted text (off by default) | zclack's container, only if you switch it on | It is pasted or copied, or taken late, you copy or dismiss it, or you turn the switch off |
| History: text, and audio with a second switch | zclack's container, only if you switch it on | You delete it. Recordings go after 30 days unless you keep them or switch that off |
| Notes of failures, without any words | macOS's log, and the last 100 in memory | macOS decides; those in memory until zclack quits |
| Settings | zclack's container | You delete the container |
| Imported models | zclack's container | You remove them in Settings |
| Models built into the app | Inside the app, read only | The app is removed |

The container is `~/Library/Containers/dev.zclack.app`. An update keeps it, and the uninstaller asks before deleting it. History and the draft are kept out of backups and Spotlight, and nothing syncs them. Text blocked by a password field is never saved. [PRIVACY.md](../PRIVACY.md) has the full account, with the limits of deleting. ([ADR-009](../DECISIONS.md#adr-009-dictation-core-slice), [ADR-015](../DECISIONS.md#adr-015-opt-in-local-history), [ADR-016](../DECISIONS.md#adr-016-verified-model-import))

## How the promises are checked

| Promise | What enforces it | What checks it |
|---|---|---|
| The app can't use the network | The sandbox, without a network entitlement | The built app must have exactly the three entitlements above |
| The speech library's own downloader stays off | It is switched off at launch, before any engine exists | A source check, and an app test after a real launch |
| Cleanup never leaves the Mac | Only the on-device model is used | No source and no part of the executable may name Private Cloud Compute |
| The models are the known ones | A list of fingerprints (SHA-256) | Every bundled file at build time, every imported file at import |
| Copied text stays on this Mac | One function for all clipboard writes | A source check finds any other write |
| History never syncs | iCloud is switched off for the database | A source check of every database setup |
| The log takes no text | One source file writes it, and it takes only a fixed place and an error | A source check that no other code calls a logging function |
| zclack does not watch your typing | It registers its own hotkey and uses no API that watches keys | The source and the built app are searched for the known ones |
| Only approved code ships | The app's list of dependencies | The linked code, and a license entry for every library, at its exact version, and every importable model |

`Tools/ci/run-all.sh` runs all of them, on the developer's Mac and on GitHub's runners. `Tools/install.sh` runs the privacy checks before it installs anything, so what you install never depends on a hosted build. ([ADR-023](../DECISIONS.md#adr-023-checks-on-github-and-dependabot)) A self-test plants violations and confirms that the checks catch them. See [Test and verify](development.md#test-and-verify).

## Keeping the diagrams true

The diagrams name roles first and today's engine second, so replacing an engine changes a label and not the picture. Redraw one when its question gets a new answer:

| Diagram | Question | Changes when |
|---|---|---|
| [What stays on the Mac](#what-stays-on-the-mac) | What can leave or enter the Mac, and who asks for it? | An entitlement, a download or a way of distributing zclack changes |
| [From speech to text](#from-speech-to-text) | How does sound become the pasted text? | A pass is added, dropped or reordered |
| [How a dictation ends](#how-a-dictation-ends) | Where are my words afterwards? | Text can be delivered in a new way |
| [Building blocks](#building-blocks) | Which part may depend on which? | A package or a dependency direction changes |

They are [Mermaid](https://mermaid.js.org) text in this file, and GitHub draws them. Keep tuned values such as thresholds and waiting times out of them.
