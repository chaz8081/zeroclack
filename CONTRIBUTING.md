# Contributing

zclack is made for personal use. One person maintains it, so an answer may take time, and not every change will be taken. Nothing here promises support or releases.

## Before the work

Discuss an idea in [an issue](https://github.com/chaz8081/zeroclack/issues/new/choose) first. Issues are public: don't paste dictated text, and don't attach recordings that others shouldn't have. Report a vulnerability [privately](SECURITY.md).

## What fits

- **Privacy comes first.** No network access, no telemetry and no new entitlement. A new promise ships with a check that fails when it is broken, and with its line in [PRIVACY.md](PRIVACY.md).
- **Native macOS.** Swift, SwiftUI and AppKit.
- **Permissive licenses only,** for libraries and models. [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) lists what zclack uses.

## A pull request

- [Development](docs/development.md) says how to build and test zclack, and what else [a change](docs/development.md#make-a-change) may need.
- Keep to one topic.
- Add tests that fail without the change.
- A license or privacy trade-off needs an entry in [DECISIONS.md](DECISIONS.md) and the maintainer's approval.

## License

A contribution you submit is under the project's license, the [Apache License 2.0](LICENSE), unless you say otherwise (section 5 of the license).
