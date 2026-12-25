# Record another voice

> **Guide.** How to record another person for the accuracy measurements. About ten minutes for each person.

zclack's published error rate comes from one person. Each new voice reads the same 25 prompts, so the numbers can be compared.

## Prepare

- The Mac and microphone you normally dictate with, in a quiet room. For a second measurement in a noisy place, use another label.
- The speech models and Apple's speech assets for `zclack-spike`. If the owner's measurements run on this Mac, both are there.
- Microphone permission for your terminal (System Settings > Privacy & Security > Microphone). macOS asks the first time.
- A label for the person: `voice-02`, then `voice-03` and so on. Never a name, not in the label, not in a file and not in a note. If you must remember which person has which label, keep that list outside this repository.
- Run the commands in your main checkout of the repository.

## Read this to the person first

> I want to measure how well my dictation app understands other people. You would read 25 short, made-up sentences aloud, and your voice is recorded. The recordings stay on my Mac. They are not uploaded and not put in the project's repository, and the speech recognition runs on the Mac itself. My Mac's backups may hold a copy.
>
> I may publish how many words the app got wrong for "voice-02", with examples of wrongly heard words, and a rough description such as your accent and the room. Your name is not published or stored with the recordings. The repository may become public, and what is published there is hard to take back.
>
> You can stop at any time. If you ask me later, I delete the recordings and the text made from them.
>
> Are you happy to do this?

Record only after a clear yes.

## Record

```bash
xcrun swift run -c release --package-path Tools/spike zclack-spike record --voice voice-02
```

For each prompt: press Enter, let the person read, press Enter, then Enter to keep the take or `r` to redo it. `q` stops; the same command goes on where it stopped.

The prompts marked as noisy ask for music or a fan. Do the same as for the first voice, or write down that you did not.

If the person reads something else than the prompt, redo the take. The prompt text is what the result is compared with.

## Measure

One table for all voices, without added noise:

```bash
xcrun swift run -c release --package-path Tools/spike zclack-spike voices --set dictation --set voice-02 --set voice-03
```

`dictation` is the owner's set. Add `--snr 10` to also measure with other people talking in the background; that needs the LibriSpeech clips (`Tools/spike/scripts/fetch-librispeech.sh`).

With 25 prompts (about 450 words) one word is about 0.2 percentage points. Do not rank voices that differ by a few words.

## Write down

For each label, without anything that identifies the person:

- the date, and the version of the code (`git log -1 --format=%h`)
- the microphone and the room (quiet, fan, music, café)
- broadly, the accent and whether English is the first language, only if the person agrees
- whether any take was read differently from its prompt
- the row of the table

## Where it is kept, and how to delete it

| What | Where |
|---|---|
| Recordings and the list of prompts read | `Tests/fixtures/voice-02/` |
| Text the app made from them | `build/voices/voices__voice-02.json` |
| Only if you used `zclack-spike run` | `docs/spike/results/*__voice-02*` |

Git ignores all three. To delete one person:

```bash
rm -rf Tests/fixtures/voice-02
find build/voices docs/spike/results -name '*voice-02*' -delete
```

Then check with `ls` that nothing is left. Backups (Time Machine and others) keep their copies until they expire or you remove them there.
