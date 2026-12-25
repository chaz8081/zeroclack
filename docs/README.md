# Documentation

Start with [the project's README](../README.md) if you are new to zclack. This page lists everything else.

## Living documents

These describe zclack as it is now. Correct them when zclack changes.

| Document | For | What it answers |
|---|---|---|
| [Install](user-guide/install.md) | Users | How do I install, update or remove zclack? |
| [Usage](user-guide/usage.md) | Users | How do I dictate, and what do the settings do? |
| [Privacy](../PRIVACY.md) | Users | What happens to my audio and text, and how can I check? |
| [Security](../SECURITY.md) | Everyone | How do I report a vulnerability privately? |
| [Changelog](../CHANGELOG.md) | Users | What changed, and what do the version and build numbers mean? |
| [Contributing](../CONTRIBUTING.md) | Contributors | How do I report a problem or propose a change? |
| [License](../LICENSE) | Everyone | What may I do with zclack's own code? |
| [Third-party licenses](../THIRD_PARTY_LICENSES.md) | Users, developers | Whose code and models does zclack use, and under which licenses? |
| [Architecture](architecture.md) | Developers | How is zclack built, what depends on what, and why? |
| [Development](development.md) | Developers | How do I build, test and measure it? |
| [Release](release.md) | Owner | How would zclack be shared, and what does each release take? |
| [Decisions](../DECISIONS.md) | Developers, owner | What was decided, when, and for which reasons? New entries are added; old ones stay. |
| [Brand assets](assets/README.md) | Developers | Which logo, colors, badges and screens are there, and how are they redrawn? |
| [Backlog](backlog.md) | Owner | What is next, and what waits for a decision? |
| [Open hand checks](verification/open-checks.md) | Owner | What can only a person check, and is still open? |
| [Check list: install, setup, panel, menu and Settings](verification/2026-12-22-ux-and-install.md) | Owner | The first list to work through. Its results are still to be filled in. |
| [Check list: pasting on macOS 27.3](verification/2026-12-25-macos-27-3.md) | Owner | For a virtual machine or a second Mac with 27.3, before the owner's Mac gets the update. |
| [Record another voice](verification/record-another-voice.md) | Owner | How do I measure how well zclack hears someone else? |

## Records

These say what was planned, measured or checked on a date. They keep their content when zclack changes; only paths to moved files are corrected. A note at the top of each says what came of it. When a record and a living document disagree, the living document is right.

### Specs and plans

A spec says what to build. A plan says how it was built, step by step. The two have the same file name.

| Date | Subject | Spec | Plan | Decision |
|---|---|---|---|---|
| 2026-11-29 | The whole app | [spec](records/specs/2026-11-29-app-design.md) | See the next four rows | Named in its text |
| 2026-11-29 | Comparison of speech engines | | [plan](records/plans/2026-11-29-spike.md) | ADR-008 |
| 2026-11-29 | App shell | | [plan](records/plans/2026-11-29-app-scaffold.md) | ADR-008 |
| 2026-11-30 | First dictation | | [plan](records/plans/2026-11-30-dictation.md) | ADR-009 |
| 2026-11-30 | Text cleanup | | [plan](records/plans/2026-11-30-text-cleanup.md) | ADR-010 |
| 2026-12-01 | Spoken numbers | [spec](records/specs/2026-12-01-spoken-numbers.md) | [plan](records/plans/2026-12-01-spoken-numbers.md) | ADR-011 |
| 2026-12-22 | Interface and installer | [spec](records/specs/2026-12-22-ux-and-install.md) | [plan](records/plans/2026-12-22-ux-and-install.md) | ADR-017, ADR-018 |

Code comments that say "spec §" mean the sections of the 2026-11-29 spec.

### Evaluations

| Date | Question | Decision |
|---|---|---|
| 2026-11-29 | [Which speech engines?](spike/report.md) (raw results in [`spike/results`](spike/results)) | ADR-008 |
| 2026-12-01 | [Does text cleanup help without changing the meaning?](records/evaluations/2026-12-01-text-cleanup.md) | ADR-010, ADR-013 |
| 2026-12-01 | [Are spoken numbers written well?](records/evaluations/2026-12-01-spoken-numbers.md) | ADR-011 |
| 2026-12-01 | [Where does punctuation go wrong?](records/evaluations/2026-12-01-punctuation.md) | ADR-010 |
| 2026-12-01 | [Can text be confirmed sooner?](records/evaluations/2026-12-01-confirmation-latency.md) | ADR-013 |
| 2026-12-23 | [What happens around a pause?](records/evaluations/2026-12-23-pauses.md) | ADR-020 |
| 2026-12-23 | [Does FluidAudio 0.18.7 keep the words of long speech?](records/evaluations/2026-12-23-fluidaudio-0.18.7.md) | None needed: zclack uses 0.18.7 |
| 2026-12-24 | [Which words are invented or lost?](records/evaluations/2026-12-24-invented-and-lost-words.md) | ADR-024 |
| 2026-12-24 | [What about phrases that Parakeet skips?](records/evaluations/2026-12-24-skipped-phrases.md) | ADR-026 |
| 2026-12-24 | [How well does zclack hear other voices and a noisy room?](records/evaluations/2026-12-24-voices-and-noise.md) | None yet |
| 2026-12-24 | [Could zclack insert text as an input method?](records/evaluations/2026-12-24-input-method.md) | ADR-033 |

### Finished checks and reviews

| Date | Record |
|---|---|
| 2026-11-30 | [Owner check: first dictation](records/checks/2026-11-30-dictation.md) |
| 2026-12-01 | [Owner check: text cleanup](records/checks/2026-12-01-text-cleanup.md) |
| 2026-12-01 | [Review of Apple's terms for Foundation Models](legal/foundation-models-terms.md), to be repeated before zclack is shared |

## Where a new document goes

- **Something that stays true:** extend a living document above rather than starting a new one.
- **A decision:** a new entry in [DECISIONS.md](../DECISIONS.md), and a row in its index.
- **A spec, plan or evaluation:** `docs/records/specs`, `plans` or `evaluations`, named `YYYY-MM-DD-subject.md`. A plan has the same name as its spec.
- **A check list for the owner:** `docs/verification` while it is open, `docs/records/checks` once it is done.

Three things stay outside this scheme because scripts or bundled files name their paths: `docs/spike` (the evaluation harness reads and writes it), `docs/legal` (`THIRD_PARTY_LICENSES.md` names it), and the Markdown files in the root of the repository.
