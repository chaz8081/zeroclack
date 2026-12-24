# UX polish and simple install

> **Record.** Design of 2026-12-22, built as [ADR-017](../../../DECISIONS.md#adr-017-local-installer) and [ADR-018](../../../DECISIONS.md#adr-018-ux). For zclack as it is now, read [the architecture](../../architecture.md).

- **Date:** 2026-12-22
- **Status:** Design approved by the owner in chat (2026-12-22: "Just me for now", panel A). Written spec approved 2026-12-22.
- **Context:** Dictation, cleanup, settings, history and model import work, but zclack still looks like a development build. It runs from `build/DerivedData`, has no icon, opens on a dense checklist, shows engine names while you talk, and has an 11-item menu.
- **Goal:** zclack installs and updates with one command, guides a new user to a first successful dictation, and stays quiet and clear in daily use.

## 1. Scope

In: a local installer, an app icon, guided setup, the dictation panel, the menu, Settings, wording, accessibility.

Out: `.dmg`, notarization, auto-update, a website, sounds, changes to recognition or cleanup.

Constraints that stay: no new dependency, no new entitlement, no network access, native macOS controls, macOS 26 or later. `Tools/ci/run-all.sh` must pass.

## 2. Installer

`Tools/install.sh` installs or updates zclack. The owner runs it in Terminal.

1. **Check prerequisites:** Apple Silicon, macOS 26, Xcode, XcodeGen, and the signing identity. Each failure names the one thing to do next. All checks run before anything is changed.
2. **Models:** if the local model folder is missing, say what will be downloaded, from where and how large it is, and ask. On yes, run the existing `zclack-spike fetch-models`. On no, stop.
3. **Build** with `Tools/ci/build-app.sh`, signed with `zclack Local Signing` (or `ZCLACK_SIGN_IDENTITY`). If the identity is missing, stop and point to the README's certificate steps. The script never creates or trusts a certificate.
4. **Check** the build with `Tools/ci/check-privacy.sh`. A failure stops the install.
5. **Replace** `/Applications/Zclack.app`:
   - Copy the new app beside the old one under a temporary name and verify its signature.
   - If zclack is running, say that it will quit and wait for Return, or for the user to quit it; with no input, stop. Then ask it to quit, and wait up to 10 seconds. If it doesn't quit, stop and leave the installed app as it was.
   - Move the old app aside, move the new one in, then delete the old one. If the second move fails, put the old app back.
6. **Remove the build copy** in `build/DerivedData.noindex/Build/Products/Release`, so macOS sees only one Release copy of `dev.zclack.app`.
7. **Open** the installed app and print its version and location.

Settings, history and imported models live in the sandbox container and are not touched. Permissions should carry over, because the bundle id and signing certificate stay the same. The owner confirms this on the first install.

`Tools/install.sh --uninstall` quits zclack (after the same wait for Return) and removes the app. It then asks separately, with No as the default, whether to delete settings, history and imported models (the container). If macOS refuses to delete the container, the script says so and names the folder to remove in Finder. It leaves the certificate, the downloaded models and Apple's speech model alone, and says so.

The version becomes 0.2.0. The build number is the git commit count, so About and the menu show which build is installed. `Tools/install.sh --version` compares it with the source code.

## 3. App icon

A keycap with a sound wave where the letter would be: "a key that listens". It is indigo with a pale key face, on Apple's standard macOS icon grid.

`Tools/icon/make-icon.swift` draws it with Core Graphics and writes every size into `App/Assets.xcassets/AppIcon.appiconset`. Both the script and the PNGs are committed, so the artwork is original and reproducible. Images of 32 pixels or fewer use three bars instead of five so they stay legible.

The menu-bar icon stays a template symbol: `waveform` when idle, `waveform.circle.fill` while listening, and `waveform.badge.exclamationmark` when something stops dictation from working.

## 4. Guided setup

One window with four fixed steps and a progress indicator ("2 of 4"). Each step has one main button.

| Step | Says | Main button | Done when |
|---|---|---|---|
| Microphone | "Let zclack hear you." It listens only while you dictate. | Allow Microphone; Open System Settings if denied | access is granted |
| Speech model | "Get Apple's speech model." macOS downloads it once from Apple; then zclack works offline. | Download; Try Again after a failure | the model is ready |
| Paste | "Let zclack paste for you." Turn on zclack in the System Settings list; setup continues by itself. | Open System Settings | access is granted, or skipped |
| Try it | "Hold ⌃⌥Space and say something," with a focused text field | Done | the user clicks Done |

- **Skipping:** steps that are already done are passed over. **Skip, I'll Press ⌘V** skips the paste step. The other steps can't be skipped, but the window can be closed at any time.
- **The Download button is the consent** for Apple's model. The step's text says who downloads it and from where, so the separate confirmation dialog goes away.
- **Restart is a fallback:** a running zclack normally sees the paste permission within a second. After **Open System Settings** the step also offers **Restart zclack**, in case it doesn't. It stores the current step in preferences, and the new instance reopens setup there. If access is still off, the step says so. This replaces the `--show-setup` launch argument, which macOS ignores for sandboxed apps.
- **Try it uses the real path:** the hotkey, the panel, and a real paste into the field. If paste was skipped, the text is copied and the step says "Press ⌘V". While Parakeet loads, a line says better accuracy arrives in about 20 seconds.
- **Open at Login** is a checkbox on the last step, off by default.
- **When it opens:** at launch until setup has been finished once, or when the microphone or speech model is missing. Closing the window early does not finish setup. It never opens during a dictation. After the first finish, a missing paste permission never opens it.
- **Later:** Settings → General has **Run Setup Again…**, which starts at the first step that isn't done, or at Try it.

Existing installs have no "finished" record, so the owner sees setup once after updating, at the first step that isn't done.

## 5. Dictation panel

Panel A: a small pill that grows with your words. It stays at the bottom center of the screen and grows upward, as today.

| State | Shows | Leaves |
|---|---|---|
| Starting | pill: level meter, "Listening" | when the first words arrive |
| Speaking | card up to 520 pt wide and 5 lines: transcript, level meter, stop hint, Stop button | on stop |
| Finishing | pill: spinner, "Finishing" | when text is delivered |
| Pasted | pill: checkmark, "Pasted" | after 0.8 s |
| Nothing heard | pill: "Didn't catch that" | after 1.5 s |
| Copied | card: "Copied. Press ⌘V to paste.", Copy, Dismiss | after 10 s |
| Password field | card: "Not pasted: a password field is active.", Copy, Dismiss | on a click, or the next dictation |
| Problem | card: what happened, then what to do | after 4–5 s; stays if it holds unpasted text |

- **Stop is always visible.** The pill has a Stop button too: a dictation started from the menu must be stoppable with the mouse before any word arrives.
- **Stop hint:** "Release to paste" while the hotkey is held, otherwise "⌃⌥Space to finish". Without the paste permission it says "Release to copy".
- **Engine names go away.** When Parakeet isn't refining because it is loading or unavailable, the card says "Basic accuracy". With Apple only chosen in Settings, it says nothing.
- **Text styles stay:** confirmed text in the primary color, tentative text in the secondary color.
- **"Pasted" never delays the paste,** and a new dictation replaces it at once. It means zclack sent ⌘V: macOS doesn't tell zclack whether the app accepted it.
- **Level meter:** five bars at about 20 updates a second. `AudioCapture` gains a `level` value (0 to 1), computed from the samples it already emits. Only that one number is kept, never stored, and it is 0 when the microphone is off. The panel reads it only while listening.
- **Focus is unchanged:** the panel never takes keyboard focus while listening.

## 6. Menu

```
Ready
Start Dictation        ⌃⌥Space
Copy Last Dictation
──────────
History…               (when history is on or has entries)
Settings…              ⌘,
About zclack 0.2.0 (N)
──────────
Quit zclack            ⌘Q
```

- The first line is a short status: "Ready", "Loading speech model…", "Listening", "Finishing…". Without the paste permission it is "Ready (copies only)".
- If something needs the user, one more item appears under the status and opens the place to fix it: **Finish Setup…**, **Choose Another Hotkey…**, or **Fix Hotkey Conflict…**. Setup problems win over hotkey problems.
- **Copy Last Dictation** copies the last text from memory. It is disabled until there is one, and after text that a password field blocked. zclack already keeps this text in memory until the next dictation or quit; nothing new is stored.
- Hotkey mode and both cleanup switches move to Settings. Privacy and Acknowledgements move to Settings → About.

## 7. Settings

| Tab | Contents |
|---|---|
| General | Hotkey, hold or toggle, Open at Login, permission status with a fix button, Run Setup Again… |
| Dictation | Clean Up Text, AI Cleanup, recognition choice; **Advanced** (collapsed): models and import |
| Privacy | The "never leaves this Mac" statement, history switches, Show History…, Delete All History… |
| About | Icon, name, version and build, Privacy, Acknowledgements |

- Every existing setting keeps its stored value.
- **Open at Login** uses Apple's `SMAppService.mainApp`. The switch always shows macOS's real state. If macOS needs approval, it says so and opens Login Items. If zclack is not running from `/Applications`, the switch is disabled and says why.

## 8. Wording and accessibility

- Say what happened, then what to do. Name an engine only in Settings, About and the documents.
- Menus, buttons and window titles use macOS title case; everything else uses sentence case.
- Every icon-only control has a VoiceOver label. The level meter is hidden from VoiceOver.
- VoiceOver announces outcomes ("Pasted", "Copied", problems) but not "Listening", because the microphone would pick up the announcement.
- **Reduce Motion:** a static microphone symbol replaces the meter, and the panel changes size without animation.
- Color never carries meaning alone, and everything works in light, dark and Increase Contrast.

## 9. Code structure

`AppModel` is 734 lines. This work moves the presentation logic out instead of adding to it. The new types are small, pure where possible, and tested without a window.

| Unit | Responsibility |
|---|---|
| `Setup/SetupFlow.swift` | Which step to show, from permissions, model state, the stored step and skips. Pure. |
| `Setup/SetupView.swift` | The window and the step views |
| `Panel/PanelContent.swift` | Turns session state and results into the rows of section 5. Pure. |
| `Panel/TranscriptView.swift`, `Panel/LevelMeter.swift` | Draw the panel |
| `MenuStatus.swift` | The status line and the one problem item. Pure. |
| `Settings/LoginItem.swift` | `SMAppService` behind a protocol, faked in tests |
| `Settings/{General,Dictation,Privacy,About}Settings.swift` | One tab each |

## 10. Testing

- **Unit:** every setup step order and resume case, including a restart with access still off; every panel row; every menu status and its priority; login item states; the level of silence, a full-scale tone and a stopped microphone.
- **Existing behavior:** panel pinning, focus and hotkey tests keep passing. Tests that assert old wording change with the wording.
- **Installer:** `Tools/ci/test-install.sh` runs it against temporary folders with a fake app. It covers a fresh install, an update, a failed privacy check, a failed swap that restores the old app, and an uninstall that keeps data. `run-all.sh` runs it.
- **Looks:** the panel, setup and settings are rendered to images in light and dark mode and reviewed before the owner sees them.
- **Owner check,** recorded in `docs/verification/`: install; permissions kept after a second install; setup from a clean state; Try it; each panel outcome; Open at Login after a real login.

## 11. Documents

- DECISIONS.md: ADR-017 (local installer; amends the timing of ADR-003, not its choice) and ADR-018 (UX).
- README.md: starts with install, update and uninstall; developer details move below.
- PRIVACY.md: new menu and settings paths, the level value, Open at Login, Copy Last Dictation.
- docs/backlog.md: hand checks updated to the new paths, and the reviewers' earlier follow-ups recorded.

## 12. Order of work

1. Installer and icon.
2. Panel and level meter.
3. Setup, menu and Settings.
4. Documents and the owner check.

Each part leaves the app working and passes `run-all.sh` before it is merged.
