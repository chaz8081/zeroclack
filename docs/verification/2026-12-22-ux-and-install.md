# Owner check: install, setup, panel, menu and Settings

- **Date:**
- **macOS:**
- **zclack version and build** (Settings → About):
- **Design:** `docs/records/specs/2026-12-22-ux-and-install.md`

Go from top to bottom. Each part leaves zclack ready for the next. Write "ok" or what you saw in the **Result** column.

**Short version:** if you have little time, do the rows marked **(short)**, in order, plus "Before the first install".

## 1. Before the first install

**What the installer does to your Mac.** If there is a `/Applications/Zclack.app`, it is replaced. If zclack is running, from any folder, the installer says so before quitting it and waits for Return. Finish any dictation first. Ctrl-C at that point changes nothing.

It will not ask to download the speech models if they are already in `~/Library/Application Support/zclack-spike/Models`. They were there when this list was written, so the download itself is not checked here.

Check that the signing certificate is there. The list should include `zclack Local Signing`. If it does not, follow [Signing certificate](../user-guide/install.md#signing-certificate).

```bash
security find-identity -v -p codesigning
```

To see setup from the start, quit zclack from its menu, then clear the permissions macOS has stored for it. You will grant them again during setup. If you skip this, setup passes over the steps already granted, and you cannot do the paste rows in part 2. If the command reports an error, turn zclack off by hand in System Settings → Privacy & Security, under Microphone and under Device Control and Data Access.

```bash
tccutil reset All dev.zclack.app
```

Then install, from the folder that holds the source code. macOS may ask for your keychain password so that the build can use the certificate.

```bash
Tools/install.sh
```

## 2. Install and setup

| Check | Steps | Expected | Result |
|---|---|---|---|
| **(short)** First install | Run the command above. | It ends with `==> Installed zclack 0.2.0 (N) in /Applications`, and zclack opens. The new icon shows on the app in Finder. | |
| **(short)** Setup opens | Look at the window after the install. Click **Allow Microphone** and allow it. | **Set Up zclack** opens at "1 of 4". After you allow, it moves to "3 of 4". "2 of 4" is passed over if macOS already has Apple's speech model; if it shows, click **Download**. | |
| Paste still off after a restart says so | On "3 of 4", click **Open System Settings**. Change nothing there. Click **Restart zclack** in the setup window. | zclack restarts, setup reopens on "3 of 4" and says "Pasting is still off." | |
| Skip, then copy and ⌘V | Click **Skip, I'll Press ⌘V**. Dictate into the text field, then press ⌘V. Open the menu. | The panel says "Copied. Press ⌘V to paste.", ⌘V inserts the text, and the menu's first line is "Ready (copies only)". | |
| **(short)** Setup continues when paste is turned on | Close the setup window. Choose **Settings…** → **General** → **Allow…** next to "Paste into apps". Click **Open System Settings** and turn on zclack (if it is not listed, click **+** and choose it in Applications). | No Finder window opens. The setup window moves to the right edge of the screen and stays in view. Within a few seconds it shows "4 of 4", "Try it", without a restart. If you needed **Restart zclack**, note it. | |
| **(short)** Try it pastes into the field | Empty the text field. Hold ⌃⌥Space, say a sentence, let go. Click **Done**. | The text appears in the field without pressing ⌘V. The window closes. Quit and reopen zclack: setup does not open. | |

## 3. The panel

Open TextEdit with an empty document and keep it in front.

| Check | Steps | Expected | Result |
|---|---|---|---|
| **(short)** Pill, card, Finishing, Pasted | Hold the hotkey, wait a moment, say two or three sentences, let go. | A small pill "Listening", then a card with your words and "Release to paste", then "Finishing", then "Pasted". The text is in TextEdit. The panel never takes the cursor away. | |
| Stop with the mouse before any words | Menu → **Start Dictation**. Stay silent and click the Stop button on the pill. | The dictation ends. TextEdit still has the cursor. | |
| Nothing heard | Hold the hotkey for two seconds without speaking, then let go. | "Didn't catch that", which goes away by itself. | |
| Drag the panel while words arrive | Start from the menu and keep talking while you drag the card elsewhere. Stop. Start again. | It stays where you put it and grows upward from there. The next dictation starts at the bottom center again. | |
| Copy Last Dictation | Copy some other text. Menu → **Copy Last Dictation**. Press ⌘V in TextEdit. | The last dictation is inserted, not the other text. | |
| **(short)** Password field | Click a password field (for example on a website's sign-in page), dictate, then open the menu. Click **Dismiss**. | Nothing is typed into the field. A card says "Not pasted: a password field is active." with **Copy** and **Dismiss**, and stays. **Copy Last Dictation** is greyed out. | |
| Second display | With a second display, put the mouse pointer on it and dictate. | The panel appears on that display. | |
| Unplug a display with the panel open | Repeat the password field row on the second display. While the card is up, unplug that display. | The card moves to the remaining display, fully visible, and its buttons work. | |
| 1x display, if there is one | Dictate on a non-Retina display. | Text, edges and shadow look clean. The panel does not flicker or change size by itself. | |

## 4. Menu and hotkey

| Check | Steps | Expected | Result |
|---|---|---|---|
| Menu status | Open the menu while idle. Start a dictation from the menu and open it again, then choose **Stop Dictation**. | "Ready", then "Listening". No extra item under the first line. | |
| Hotkey conflict | In System Settings → Keyboard → Keyboard Shortcuts → Input Sources, turn on "Select next source in Input menu" (⌃⌥Space). Click zclack's **Settings…** once, go to the **About** tab, then open the menu. | "Hotkey also used by macOS" and **Fix Hotkey Conflict…**. The menu-bar icon has no warning mark. | |
| Fix with Settings already open | With Settings still on **About**, choose **Fix Hotkey Conflict…**. Then turn the macOS shortcut off again. | Settings switches to **General**, which explains the clash. After you turn it off and come back to zclack, the item is gone. | |

## 5. Settings

| Check | Steps | Expected | Result |
|---|---|---|---|
| General tab | Open **Settings…** → **General**. Change the hotkey and use it, then click **Reset to ⌃⌥Space**. Switch to **Press to Toggle**, dictate, and switch back. | Each change works at once. Both permissions show "Allowed". **Run Setup Again…** opens "4 of 4". | |
| Dictation tab | Look at **Clean Up Text**, **AI Cleanup (Apple Intelligence)** and **Recognition**. Open **Advanced**. | The models list shows both models in use. Nothing is cut off; the tab scrolls. | |
| Privacy tab | Turn on **Save history**, dictate, click **Show History…**. Then turn history off and choose what to do with the entry. | The entry is listed. | |
| **(short)** Version in the menu | Open the menu, then click **About zclack**. Run `Tools/install.sh --version`. | The menu and the About tab show the same version and build number as the script's "Installed" line. | |
| About tab | Click **Privacy…** and **Acknowledgements…**. | Icon, "zclack", version and build. Both windows open. | |
| **(short)** Only one zclack in Spotlight | Press ⌘Space and type `zclack`. | One app, the one in Applications. | |

## 6. Looks and accessibility

| Check | Steps | Expected | Result |
|---|---|---|---|
| Settings tab bar, light and dark | With Settings open, switch System Settings → Appearance between Light and Dark. Automated tests cannot draw this bar. | All four tabs are readable and the selected one is clear in both. | |
| Panel in dark mode | In Dark, dictate over a bright window and over a dark one. | The panel's blurred background keeps text readable, and the "Finishing" spinner is visible. Go back to your usual appearance afterwards. | |
| Reduce Motion | Turn on Reduce motion (System Settings → Accessibility → Motion) and dictate. Turn it off again. | A still microphone symbol replaces the moving bars. | |
| VoiceOver on setup | Turn on VoiceOver (⌘F5). Choose **Run Setup Again…** and move through the window. | The step number, title, text, field, switch and button are all read. | |
| VoiceOver speaks outcomes while zclack is not active | Close setup. With VoiceOver on and TextEdit in front, dictate once, then dictate silence. Turn VoiceOver off. | "Pasted" and "Didn't catch that" are spoken. "Listening" is not. | |

## 7. Warning icon and Open at Login

| Check | Steps | Expected | Result |
|---|---|---|---|
| Menu-bar warning icon | Turn off zclack under Privacy & Security → Microphone. Quit and reopen zclack. Then turn it on again and reopen. | The menu-bar icon has a warning mark, the menu says "Setup needed" with **Finish Setup…**, and setup opens on "1 of 4". All of it clears when access is back. | |
| **(short)** Open at Login turns on | In Settings → General, turn on **Open at Login**. | The switch stays on, and zclack is listed in System Settings → General → Login Items. | |
| Open Login Items | Turn on **Open at Login** in Settings → General. In System Settings → General → Login Items, turn zclack off, then look at zclack's Settings again. | Either zclack says "Allow zclack in Login Items to finish." with **Open Login Items**, which opens that page, or the switch shows off. Note which. | |

## 8. Second install, login and uninstall

Before this part, change one setting (for example turn on **Press to Toggle**) and turn **Open at Login** on (approve it in Login Items if zclack asks). Then install again:

```bash
Tools/install.sh
```

| Check | Steps | Expected | Result |
|---|---|---|---|
| **(short)** Second install keeps permissions and settings | Run the command above with zclack running. When it asks, press Return. Then dictate into TextEdit. | The script waits for Return before quitting zclack. No permission prompt and no setup window. The text is pasted. Your changed setting is still there. | |
| **(short)** Open at Login after logging out and in | Log out of macOS and back in. | zclack's icon is in the menu bar without you opening it, and dictation works. Turn **Open at Login** off afterwards if you do not want it. | |

For the last row, turn **Open at Login** off, then run this. Answer `N`, or just press Return.

```bash
Tools/install.sh --uninstall
```

| Check | Steps | Expected | Result |
|---|---|---|---|
| Ctrl-C at the question | Run the command above with zclack running, and press Ctrl-C when it asks for Return. | zclack keeps running and stays in `/Applications`. | |
| Uninstall, answering No | Run the command again. When it asks for Return, quit zclack from its menu instead. Then answer the question about your data. | The script says `==> zclack has quit` and carries on by itself. zclack is gone from `/Applications`. The script says "Kept your settings, history and imported models" and mentions Login Items. | |

Install again to keep using zclack. Your settings should be as you left them.

```bash
Tools/install.sh
```
