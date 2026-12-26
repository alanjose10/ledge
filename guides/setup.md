# Installation and development

[← Ledge](../README.md) · [Build and run](#build-and-run) · [Signature and permissions](#signature-and-permissions) · [Run an isolated instance](#run-an-isolated-instance) · [Draw the pages to PNG files](#draw-the-pages-to-png-files) · [Make a release](#make-a-release)

## Build and run

For new widgets and changes to existing tiles, see the [widget style guide](../WIDGET_STYLE.md).

You need macOS 15 or later and a Swift 6 toolchain.

```sh
make test     # run the unit tests
make app      # build and sign build/Ledge.app
make run      # stop the app, build it, then open it
make stop     # stop the app
make install  # put a link to ledgectl in ~/.local/bin
make clean    # remove the build output
```

`make run` stops a running instance first, because otherwise `open` would only bring the old instance to the front. `make stop` sends `SIGTERM`, and the app then saves its state and removes the socket file, the same as **Quit**.

Only one instance runs per config folder. A second one finds the socket of the first and quits. To run a second instance for a check, see [Run an isolated instance](#run-an-isolated-instance).

The app has no Dock icon. You control it from the menu bar item.

The app icon is the session pet on a ledge. It shows in Finder, in the permission lists of System Settings, in Login Items and on timer notifications. `Resources/AppIcon.icns` holds it, and `make app` copies that file into the bundle. To change the drawing, edit `scripts/make-icon.swift`, run `swift scripts/make-icon.swift` from the repository root and commit the new `.icns` file. `swift scripts/make-icon.swift --png <folder>` writes each size as a PNG, with an enlarged copy of the small sizes, so that you can look at them first.

The panel needs a second display, which can be the Edge or any other display. The app never puts the panel on the main display. On a Mac with only one display, the simulator window takes its place and shows the same grid at half size. The simulator is a panel at the normal window level, and a tap in it doesn't activate the app, so the app in front keeps focus just as it does with the real panel.

`make app` signs the app with an ad-hoc signature. To use a different identity, set `CODESIGN_IDENTITY`. See [Signature and permissions](#signature-and-permissions).

## Signature and permissions

A `keystroke` action and **Touch Other Apps** need the Accessibility permission. The Calendar tile needs the Calendar permission, and the timer notification needs the Notifications permission. See [Calendar and Notifications](#calendar-and-notifications).

macOS ties the Accessibility permission to the signature of the app. An ad-hoc signature changes with every build, so the app loses the permission after each `make app`. To keep the permission, sign the app with a stable identity.

Create a self-signed code signing certificate once:

1. Open Keychain Access.
2. Choose **Keychain Access > Certificate Assistant > Create a Certificate…**.
3. Type a name, for example `Ledge Signing`.
4. Set **Identity Type** to **Self Signed Root**.
5. Set **Certificate Type** to **Code Signing**.
6. Click **Create**.

Build the app with that identity:

```sh
CODESIGN_IDENTITY="Ledge Signing" make app
```

Then grant the permission:

1. Start the app with `open build/Ledge.app`.
2. Tap a `keystroke` button, or choose **Grant Accessibility Permission…** in the menu bar item.
   **Grant Accessibility Permission…** also shows while **Touch Other Apps** is on.
3. In **System Settings > Privacy & Security > Accessibility**, turn on **Ledge**.
4. If Ledge isn't in the list, click **+** and choose `build/Ledge.app`.

If you build with a different identity, macOS asks for the permission again.

### Input Monitoring

Touch on the Edge needs the Input Monitoring permission. See [Touch](dashboard.md#touch).

- The app asks once, on the first start with the Edge connected.
- To grant it later, choose **Grant Input Monitoring Permission…** in the menu bar item.
  Then turn on **Ledge** in **System Settings > Privacy & Security > Input Monitoring**.
- After you grant it, open the menu bar item, and the app tries again to open the touch device.
- A stable signature keeps the permission across builds. An ad-hoc build loses it, the same as the Accessibility permission.

### Calendar and Notifications

- `core.calendar` needs the Calendar permission with full access to events. The app asks on the first start with a calendar tile in the layout.
  To grant it later, choose **Grant Calendar Access…** in the menu bar item. See [Calendar](widgets.md#calendar).
- The notification at the end of a timer needs the Notifications permission with alerts and sound. The app asks the first time a timer starts.
  There's no menu item for it, so to change it, use **System Settings > Notifications > Ledge**.
  Without the permission, the timer still works and only the tile pulses.
- A stable signature keeps both permissions across builds. An ad-hoc build can lose them.
- In [private mode](#run-an-isolated-instance), the app asks for neither.

## Run an isolated instance

Set `LEDGE_HOME` to an absolute path to run a second instance next to your own, for example for an automated check. The app and `ledgectl` then keep all their files in that folder: `layout.json`, `state.json`, `ledge.sock` and `instance.lock`. If the socket path in that folder is too long for a socket address, the socket goes to `ledge-<hash>.sock` in your user's temporary folder instead. `ledgectl` finds the same path, and two spellings of the same folder give the same path.

These values are errors: an empty value, a relative path, and a path to the default folder, including one with different case, a double slash or a symlink. In those cases `ledgectl` exits with `2` and the app quits at start, and neither of them falls back to the default folder. The app also quits with `2` when the folder is a file or a symlink, or when it can't create the folder.

In this private mode the app:

- creates no panel and no menu bar item, so nothing covers a display;
- shows no simulator window, unless `LEDGE_SIMULATOR=1`;
- never changes the login item, and never reads or writes its saved settings;
- never asks for a permission and sends no weather request;
- doesn't read the calendar, so a calendar tile shows `No calendar access`, and sends no timer notification (timers still work);
- refuses the `keystroke`, `shell`, `shortcut`, `open-app`, `open-layout` and `open-url` actions with `off in private mode`,
  even inside a `multi`. The socket gets `forbidden` for every action except `page`;
- brings no app to the front when you tap a Claude Code session;
- loads no web pages. A web widget shows the text `Web pages are off in private mode.`

The `page` action, the layout store, the state store and the socket server still run. Run `swift build` first; the app binary is `.build/debug/LedgeShell`.

```sh
home=$(mktemp -d)
LEDGE_HOME=$home .build/debug/LedgeShell & pid=$!
sleep 1
LEDGE_HOME=$home .build/debug/ledgectl ping
LEDGE_HOME=$home .build/debug/ledgectl layout problems
kill $pid
```

## Draw the pages to PNG files

To look at a style change without a panel, you can draw each page of a layout into a PNG file. The window never shows on screen. The web widget loads no page, and the tiles show fixed sample state.

```sh
LEDGE_SNAPSHOT_DIR=/tmp/ledge-pages swift test --filter SnapshotTests
```

Create the folder first. The test writes one file per page, named `page-<index>-<name>.png`. Without `LEDGE_SNAPSHOT_LAYOUT`, it draws the default layout; set that variable to the path of a layout file to draw that file instead. Without `LEDGE_SNAPSHOT_DIR`, the test doesn't run.

The [README sample layout](../assets/readme-layout.json) has two pages. Allow one minute per page for the system graph. Run this command from the repository root.

```sh
out=$(mktemp -d)
LEDGE_SNAPSHOT_DIR="$out" LEDGE_SNAPSHOT_LAYOUT=assets/readme-layout.json \
  LEDGE_SNAPSHOT_ATTENTION=full LEDGE_SNAPSHOT_GITHUB=1 LEDGE_SNAPSHOT_WAIT_MS=60000 \
  swift test --filter SnapshotTests.drawPages
open "$out"
```

For the usage tile, set `LEDGE_SNAPSHOT_USAGE` to a JSON file with [sample provider data](usage.md#claude-and-codex-side-by-side). The test uses local app icons and a placeholder for web content. The README image includes a separate signed-out capture of YouTube Music and custom Chrome icons. The sample uses SF Symbols for both Chrome buttons. Both buttons open Chrome with its default profile behavior.

## Make a release

A release is an arm64 app in a zip on the GitHub releases of `alanjose10/ledge`, and a Homebrew cask in the tap repo `alanjose10/homebrew-ledge`. The workflow `.github/workflows/release.yml` builds, signs and publishes each release. No release comes from a local build.

Use the same signature identity for each release. macOS ties the Input Monitoring and Accessibility permissions to the leaf certificate of the signature. A different certificate makes macOS ask each user again. The release script refuses an ad-hoc signature.

The identity is the self-signed certificate `Ledge Signing`, with the SHA-1 `B8116DD6DEB778486F9730F49E993F4AA48602F5`. Its private key is a high-value secret. A person with the key can sign an app that keeps the Input Monitoring and Accessibility permissions of each user. Keep the key in three places only: your login keychain, your `.p12` backup and the GitHub environment `release`.

### Back up the identity

Back up the identity before the first release:

1. Open Keychain Access and find the certificate `Ledge Signing` in the login keychain.
2. Expand it, and make sure that it has its private key.
3. Select the certificate and its key, and choose **File > Export Items…**.
4. Save the file as `.p12` with a strong password. Keep the file and the password in a safe place.

### Set up the environments

The workflow reads its secrets from two GitHub environments. Set them up once in the settings of `alanjose10/ledge`, under **Environments**:

1. Create the environment `release`.
   - Add yourself as a required reviewer. The build job then waits for your approval before it can read the signing key.
   - Limit the deployment branches and tags to the tag pattern `v*`.
   - Add the secret `LEDGE_SIGNING_P12_BASE64`: the `.p12` backup, as base64. Make it with `base64 -i Ledge-Signing.p12`.
   - Add the secret `LEDGE_SIGNING_P12_PASSWORD`: the password of the `.p12` file.
2. Create the environment `tap`.
   - Limit the deployment branches and tags to the tag pattern `v*`. It has no reviewer, because the build job already has your approval.
   - Add the secret `TAP_DEPLOY_KEY`: the private part of an SSH key. Its public part is a deploy key with write access on `alanjose10/homebrew-ledge` only.

Also set these protections on `alanjose10/ledge`:

- The tag ruleset `Release tags` on `refs/tags/v*` blocks updates and deletions, so that a release tag cannot move. Only a repository admin can go around it, for example to delete the tag of a failed release.
- In **Actions > General**, allow only actions by GitHub, and require that actions are pinned to a full commit SHA.
- The default permission of the workflow token is read only.

To make the tap key, run `ssh-keygen -t ed25519 -N "" -C "ledge release" -f tap-deploy-key`. Add `tap-deploy-key.pub` as a deploy key with write access in the settings of `alanjose10/homebrew-ledge`. Put the contents of `tap-deploy-key` into the secret `TAP_DEPLOY_KEY`. Then delete both files.

Delete the temporary `.p12` copy and its base64 text after you add the secrets. Do not put the secrets into repository secrets or organization secrets. Only the jobs of their environment must see them.

### Publish a release

1. Optional: update the version in `Resources/Info.plist`, then commit the change and push it to `main`. The tag sets the version of the release bundle. A source build shows the version in `Resources/Info.plist`, followed by `(source build)`, in the menu and in `ledgectl version`. The release build sets `CFBundleVersion` to the version too, and the app takes equal values as the sign of a release, so keep `CFBundleVersion` in `Resources/Info.plist` different from the version.
2. Optional: do a dry run on your Mac. See [Do a local dry run](#do-a-local-dry-run).
3. On GitHub, open **Releases > Draft a new release**.
4. Type a new tag `vMAJOR.MINOR.PATCH`, for example `v0.2.0`, and select `main` as the target.
5. Write the release notes. Do not select **Set as a pre-release**.
6. Click **Publish release**.
7. Approve the job of the environment `release` when GitHub asks.
8. Check the result with `brew update` and `brew upgrade --cask ledge`.

The workflow has four jobs:

- **Build and sign** runs on a macOS runner with Xcode 27.2. It stops if the tag is not `vMAJOR.MINOR.PATCH`, if the release is a pre-release or a draft, or if the tag commit is not on `main`. It runs the test suite, and a failed test or a compiler warning stops the release. It imports the `.p12` into a temporary keychain with a random password, and it deletes the `.p12` file immediately. It stops if the keychain does not hold exactly the identity `B8116DD6DEB778486F9730F49E993F4AA48602F5`. Then it runs `scripts/release.sh` and writes `SHA256SUMS`. At the end, it deletes the temporary keychain, also after a failure.
- **Attest the zip** has no secrets and runs no code of the repo. It checks `SHA256SUMS` and makes a build attestation for `Ledge-<version>.zip`: a record, signed through Sigstore and kept by GitHub, that says this workflow made the zip from the commit of the tag. It is the only job that can get an OIDC token. The upload waits for this job, so no release zip is public without its record. To check a zip, run `gh attestation verify Ledge-<version>.zip --repo alanjose10/ledge`.
- **Upload to the release** has no secrets. It checks `SHA256SUMS` and uploads `Ledge-<version>.zip` and `SHA256SUMS` to the release. If an asset with the same name exists, the upload fails. It then downloads the zip from the release and compares its SHA-256.
- **Update the Homebrew tap** copies the cask to `Casks/ledge.rb` in `alanjose10/homebrew-ledge`, and pushes the commit `Update Ledge to <version>` to `main`. It uses the deploy key, and it accepts only the GitHub SSH host keys in the workflow. If the cask does not change, the job stops without a commit.

If **Attest the zip** fails, nothing is uploaded yet, so run the failed job again from the **Actions** tab. If a job fails after the upload, delete the assets of the release on GitHub. Then run the workflow again from the **Actions** tab, or delete the release and the tag and publish it again.

The cask template is `packaging/Casks/ledge.rb`. `brew uninstall` and `brew upgrade` send **Quit** to each app with the bundle identifier `io.github.alanjose10.Ledge`. This includes a source build that runs from `build/Ledge.app`.

### Do a local dry run

The release script builds and checks a release on your Mac, and it publishes nothing:

```sh
CODESIGN_IDENTITY=B8116DD6DEB778486F9730F49E993F4AA48602F5 \
  LEDGE_SIGNING_LEAF_SHA1=B8116DD6DEB778486F9730F49E993F4AA48602F5 \
  scripts/release.sh 0.2.0
```

The script builds `build/Ledge.app` for arm64 only, and verifies the signature. Run it on an Apple silicon Mac. An x86_64 build gives linker warnings, so a release has no Intel build. The script stops if the designated requirement does not name the leaf certificate. If `LEDGE_SIGNING_LEAF_SHA1` is set, the script also stops if the leaf certificate has a different SHA-1. The workflow always sets it. Then the script writes `build/release/Ledge-0.2.0.zip` and the cask `build/release/ledge.rb` with the SHA-256 of the zip.

The script replaces `build/Ledge.app`. Run it in a worktree if the app runs from the main checkout.

### Rotate or revoke the keys

If a key leaks, or you stop the releases:

1. Delete the secrets `LEDGE_SIGNING_P12_BASE64` and `LEDGE_SIGNING_P12_PASSWORD` from the environment `release`.
2. Delete the secret `TAP_DEPLOY_KEY` from the environment `tap`.
3. Remove the deploy key from the settings of `alanjose10/homebrew-ledge`.

To rotate the tap key, make a new key pair as above, add the new deploy key, and replace the secret. Then remove the old deploy key.

A new signing certificate makes macOS ask each user again for the Input Monitoring and Accessibility permissions. Make a new certificate only if the old private key leaks. Then change the SHA-1 in `LEDGE_SIGNING_SHA1` in the workflow, and tell the users in the release notes.
