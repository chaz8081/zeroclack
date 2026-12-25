# Release zclack

How to make a copy of zclack that other people can install. This is prepared, not in use: zclack is built from source today ([ADR-017](../DECISIONS.md#adr-017-local-installer)), and `Tools/release.sh` **has never run against Apple's service**. Its tests use fakes. Expect to correct something the first time. The reasons for this way of sharing are in [ADR-032](../DECISIONS.md#adr-032-how-zclack-would-be-shared).

- [Try it today](#try-it-today)
- [Once](#once)
- [For each release](#for-each-release)
- [What the script does](#what-the-script-does)
- [Coming from a copy built from source](#coming-from-a-copy-built-from-source)
- [Still to decide](#still-to-decide)

## Try it today

```bash
Tools/release.sh --dry-run
```

This needs no Apple account. It builds, signs ad hoc, runs the checks and writes the files into `build/release-dry-run`. It says what a real release would refuse, such as another branch than `main`, and goes on. Don't publish these files.

## Once

1. Join the [Apple Developer Program](https://developer.apple.com/programs/) (99 USD a year).
2. Create a **Developer ID Application** certificate. In Xcode: **Settings → Accounts → Manage Certificates → + → Developer ID Application**. Only the account holder can. Keep a backup of it outside this Mac.
3. Make an [app-specific password](https://support.apple.com/102654) for your Apple Account, and store it in the keychain for the notary service. The command asks for the password; the Team ID is on the membership page of your developer account:

   ```bash
   xcrun notarytool store-credentials zclack --apple-id <your Apple Account> --team-id <Team ID>
   ```

4. Create a public repository on GitHub named `chaz8081/homebrew-tap` with a folder `Casks`, and get it with `brew tap chaz8081/tap`.

The certificate and the password stay in your keychain. Nothing on GitHub needs them.

## For each release

1. Set `MARKETING_VERSION` in `project.yml`, and write that version's section in `CHANGELOG.md`. Commit both and get them onto `main` and GitHub.
2. On `main`, with nothing uncommitted:

   ```bash
   Tools/release.sh
   ```

   It asks `Send it? [y/N]` before the app goes to Apple.
3. Try the app in `build/release` if you want to: unpack the zip somewhere else than `/Applications`, and quit the installed zclack first.
4. Run the commands the script printed. They tag the commit that was built, push the tag, publish the release with the zip and its SHA-256, and copy the cask into your tap. Commit and push the tap only after the next step has passed.
5. On the repository's **Actions** page, look at **Verify release**. It downloads the published file as anyone would, compares the SHA-256, runs `verify-app.sh` with that tag's `models.sha256`, and asks Gatekeeper whether the app is notarized. It does not check whose Developer ID signed it. If it fails, take the release back with `gh release delete v<version>`, and don't push the tap.

The SHA-256 shows that a download arrived whole. That the app is yours, and was not changed, is shown by its Developer ID signature.

People install it with:

```bash
brew install --cask chaz8081/tap/zclack
```

or download the zip from the release, unpack it and move zclack to `/Applications`. Updates come the same way: `brew upgrade`, or another download. zclack does not look for them itself.

## What the script does

It stops at the first problem and names the one thing to do.

1. Checks that the working tree is clean and on `main`, that the version has a section in `CHANGELOG.md` and no tag, and that `Tools/verify-app.sh` is there.
2. Checks for the certificate and the notary profile. With several Developer ID certificates, set `ZCLACK_RELEASE_IDENTITY` to one. For another profile name, set `ZCLACK_NOTARY_PROFILE`.
3. Builds with `Tools/ci/build-app.sh`, then signs a copy again with the certificate, hardened runtime, Apple's timestamp and zclack's entitlements.
4. Runs the privacy checks on that copy.
5. Asks, sends it to Apple, waits, staples the ticket to the app and asks Gatekeeper.
6. Packs a zip, checks the unpacked app with `Tools/verify-app.sh`, and writes the SHA-256 file, the release notes and the cask into `build/release`.

It never tags, pushes or publishes. A zip rather than a disk image: it is one command, there is nothing more to sign, and Homebrew opens it as it is. The ticket is stapled to the app inside, so it opens without a network.

## Coming from a copy built from source

A released zclack is signed with Developer ID, not with `zclack Local Signing`. macOS ties permissions to the signature, so it treats it as a new app:

- It asks for the permissions again. Remove the old zclack entry under Device Control and Data Access with **−** first.
- Turn **Open at Login** off before the change and on again after it.
- Settings, history and imported models stay where they are. macOS may ask before the new signature can use them; this has not been tried.
- Remove the old app with `Tools/install.sh --uninstall` and answer No to deleting your data. Homebrew does not overwrite it.
- Don't run `Tools/install.sh` afterwards, unless you want the copy built from source back.

## Still to decide

Since macOS 27.3, Apple offers an [entitlement for assistive apps](https://developer.apple.com/news/?id=oqng0zjk) that need the Accessibility settings. It gives new installations the permission setup they had before. A developer asks Apple for it, so it needs the program membership. Apple wrote on 2026-11-16 that known apps keep working without it, and that details would follow. Whether zclack should ask for it is for then: zclack should ask for the least. It would also mean another entitlement, which the [privacy checks](development.md#privacy-checks) refuse today.
