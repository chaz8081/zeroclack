# Security

## Report a vulnerability

Please report it privately, not in a public issue or pull request. On [the repository's page on GitHub](https://github.com/chaz8081/zeroclack), open the **Security** tab and choose **Report a vulnerability**. Only the maintainer, and people added to the report, can read it.

Say what you found, how to reproduce it, and which version and build you used (Settings → About). Don't include dictated text, recordings or passwords that are not made up for the test.

## Supported version

Only the current `main` branch. There are no other maintained versions and no ready-made downloads: fixes land in `main`, and you [update from source](docs/user-guide/install.md#update).

## In scope

- **A broken privacy promise:** anything that contradicts [PRIVACY.md](PRIVACY.md), such as audio or text that leaves the Mac, is kept without being asked for, or is pasted into a password field.
- **The app:** a way around its sandbox or entitlements, or a changed speech model that zclack accepts.
- **The scripts that build, check and install zclack,** and the workflows on GitHub, such as a privacy check that passes when it should fail.

## Not in scope

- **Vulnerabilities in macOS, Apple's models or a library itself.** Report those to their makers. How zclack uses them is in scope, and so is a version of a library with a known vulnerability that affects zclack.
- **Limits that [PRIVACY.md](PRIVACY.md) already describes,** such as what remains on disk after a single history entry is deleted.
- **An attacker who already controls your Mac or your user account.**
- **Wrong or missing words.** Open an ordinary issue for those.
