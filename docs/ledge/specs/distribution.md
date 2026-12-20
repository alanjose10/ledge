# Distribution: Homebrew cask and release workflow

Status: in use since 2026-12-20. The first release from the workflow is v0.1.1.

This spec records how Ledge gets to other Macs, why it works this way, and how to maintain it.
The user procedures are in `guides/setup.md` ("Make a release") and the README ("Quick start", "Security") on `main`.
This spec does not copy those procedures. It keeps the decisions, the security model and the recovery steps.

## Goal

- A user installs Ledge with one command: `brew install --cask alanjose10/ledge/ledge`.
- A user updates with `brew upgrade --cask ledge`. The TCC permissions stay granted after an upgrade.
- The owner makes a release with one action: publish a GitHub release `vX.Y.Z` from `main`.
- The owner pays no Apple Developer Program fee.

## Parts

| Part | Where | What it does |
| --- | --- | --- |
| Release workflow | `.github/workflows/release.yml` in `alanjose10/ledge` | Builds, signs, uploads and updates the tap on `release: published`. |
| Release script | `scripts/release.sh <version>` | Builds an arm64 app, checks the signature, zips, renders the cask. It publishes nothing. |
| Bundle script | `scripts/make-app.sh` | Builds `build/Ledge.app`. `LEDGE_VERSION` sets the bundle version. |
| Cask template | `packaging/Casks/ledge.rb` | The source of the cask. `release.sh` fills the version and the SHA-256. |
| Tap repo | `alanjose10/homebrew-ledge`, file `Casks/ledge.rb` | The cask that Homebrew reads. Only the workflow changes it. |
| Release assets | GitHub releases of `alanjose10/ledge` | `Ledge-<version>.zip` and `SHA256SUMS`. |
| Claude plugin | `claude-plugin/` and `.claude-plugin/marketplace.json` | Installed with `claude plugin marketplace add alanjose10/ledge`. |

## Decisions

### Homebrew cask in a separate tap repo

- A cask installs a prebuilt `.app`. A formula builds from source, so each user would need a Swift 6 toolchain, and each local build would get a new ad-hoc signature.
- The tap repo is `homebrew-ledge`, so that `brew install --cask alanjose10/ledge/ledge` finds the tap with no `brew tap` step.
- A separate repo keeps the clone small, keeps `brew update` traffic small, and limits `brew trust --tap` to one file.
- A cask update after a release is one commit in the tap. In the app repo, it would need a PR to `main`.

### Self-signed certificate, no notarization

- The owner does not pay for a Developer ID. Releases use the self-signed identity `Ledge Signing`.
- SHA-1 of the leaf: `B8116DD6DEB778486F9730F49E993F4AA48602F5`. It is valid until 2036-12-11.
- macOS ties TCC grants (Input Monitoring, Accessibility, Automation) to the designated requirement. With this certificate, the requirement is `identifier "io.github.alanjose10.Ledge" and certificate leaf = H"b8116dd6…"`. It stays the same for each release, so the grants stay after an upgrade.
- An ad-hoc signature has a cdhash requirement. That requirement changes at each build. `release.sh` refuses an ad-hoc signature, and it stops if the requirement does not name the expected leaf.
- Gatekeeper rejects the app (`spctl`: `rejected, origin=Ledge Signing`). Therefore the cask removes the quarantine flag (see the next decision).

### Quarantine removal in the cask

- The cask runs `xattr -dr com.apple.quarantine Ledge.app` in `preflight_steps`, on the staged copy, before the move to `/Applications`.
- Homebrew 7 style rejects `postflight` ("Casks must use postflight_steps"). In a steps block, it also rejects `#{appdir}` in args. So the step works on the staged copy.
- Homebrew removed `--no-quarantine`. The official tap refuses casks that fail Gatekeeper. A personal tap can still do this.
- The README tells the user what the step does, and to install only if they trust the repo.
- Homebrew 7 asks once to trust a new tap. The user answers `y`. The README says this.

### arm64 only

- A universal build gives 3 warnings from the x86_64 slice: 2 linker warnings in `LedgeShell` (`address=… points before section(30) start`), and one deprecation warning for x86_64.
- The project rule is zero warnings. The cask has `depends_on arch: :arm64`. Intel users build from source.

### Release from GitHub Actions

- The owner publishes a release in the GitHub UI. The workflow does the rest. `release.sh --publish` was removed, so there is only one way to publish.
- The tag sets the bundle version. `Resources/Info.plist` sets only the version of source builds.
- Runner: `xcode-27` with `/Applications/Xcode_27.2.app`, the same Xcode as the owner's Mac.

### Claude hook command

- A brew install links `ledgectl` into `/opt/homebrew/bin`, not `~/.local/bin`.
- The hook command is `PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH" ledgectl claude-hook 2>/dev/null || true`.
- `~/.local/bin` comes first, so a dev build wins over a brew install. The command exits with 0 and prints nothing when `ledgectl` is absent.

## Security model

The signing key is the most valuable secret of the project. A person with the key can sign an app that macOS treats as Ledge. That app gets the Input Monitoring and Accessibility grants of each user, which is the power of a keylogger.

### Where the key lives

| Copy | Place | Protection |
| --- | --- | --- |
| Original | Owner's login keychain | macOS login keychain. It does not sync. |
| Backup file | Not recorded here. The owner knows the place. | `.p12` encryption with a strong random password. |
| Backup password | Not recorded here. It is not with the file. | End-to-end encrypted. |
| CI copy | Secrets `LEDGE_SIGNING_P12_BASE64` and `LEDGE_SIGNING_P12_PASSWORD` in environment `release` | GitHub encrypted secrets. They are write-only. They are not a backup. |

The file and its password are in different places. A leak of one alone does not give the key.

### Workflow controls

- `permissions: {}` at the top. Each job gets only what it needs.
- The signing key and the write token are never in the same job:
  - **Build and sign**: environment `release`, `contents: read`. It has the signing key.
  - **Upload to the release**: `contents: write`. It has no secrets.
  - **Update the Homebrew tap**: environment `tap`, `contents: read`. It has the deploy key only.
- The build job stops in these cases:
  - the tag is not `vX.Y.Z`
  - the release is a prerelease or a draft
  - the tag commit is not the commit of the event
  - the tag commit is not on `main`
- The build job imports the `.p12` into a temporary keychain with a random password and deletes the `.p12` at once. It stops if the keychain does not hold exactly identity `B8116DD6…`. An `if: always()` step deletes the keychain.
- `release.sh` gets `LEDGE_SIGNING_LEAF_SHA1` and stops if the leaf of the signature differs.
- The upload job uses no `--clobber`. It downloads the asset again and compares the SHA-256.
- The tap job uses a deploy key with write access on `homebrew-ledge` only. It accepts only GitHub's SSH host keys pinned in the workflow, from `api.github.com/meta` on 2026-12-20.
- Every action is pinned to a full commit SHA. Event values go into scripts through `env:` only.
- Checks at the time of writing: actionlint, zizmor (pedantic), shellcheck. All are clean.

### Repo settings (applied 2026-12-20)

- Environment `release`: required reviewer `alanjose10`, deployment limited to tags `v*`. Secrets `LEDGE_SIGNING_P12_BASE64` and `LEDGE_SIGNING_P12_PASSWORD`.
- Environment `tap`: deployment limited to tags `v*`, no reviewer (the build job already has the approval). Secret `TAP_DEPLOY_KEY`.
- Deploy key on `alanjose10/homebrew-ledge`: "ledge release workflow", id 173890502, write access. The private key was made in a temporary folder and exists only in the secret.
- Ruleset "Release tags" (id 30060672): blocks update, deletion and non-fast-forward on `refs/tags/v*`. The repository admin role can bypass it, so the owner can delete the tag of a failed release.
- Actions: only actions by GitHub are allowed, and SHA pinning is required. The default workflow token is read-only.
- No repository secrets. All secrets are environment secrets.

## Procedures

### Make a release

1. Merge the changes to `main`.
2. On GitHub, publish a release with a new tag `vX.Y.Z` on `main`. Do not mark it as a prerelease.
3. Approve the **Build and sign** job.
4. Check the run, the release assets and the tap commit `Update Ledge to X.Y.Z`.

Before a release, do a local dry run in a worktree, not in the main checkout. `release.sh` replaces `build/Ledge.app`, and the owner's dashboard runs from the main checkout. See `guides/setup.md` for the command.

### A release fails

- If a job fails after the upload, delete the release assets. Then run the workflow again from the **Actions** tab.
- To start again from zero, delete the release and the tag (the ruleset lets the admin do this), then publish again.

### Restore the identity on a new Mac

1. Copy the `.p12` backup file to the Mac.
2. Double-click it, and type the backup password.
3. Check it with `security find-identity -p codesigning`. The SHA-1 must be `B8116DD6…`.

### Rotate or revoke

- Tap key: make a new ed25519 key, add it as a write deploy key on `homebrew-ledge`, replace `TAP_DEPLOY_KEY` in environment `tap`, then remove the old deploy key.
- Signing key: make a new certificate only if the private key leaks. Each user must then grant the permissions again. Change `LEDGE_SIGNING_SHA1` in the workflow, replace the two secrets, make a new backup, and tell the users in the release notes.
- If a key leaks: delete the secrets first, then remove the deploy key.

### Install and remove on a user Mac

- Install: `brew install --cask alanjose10/ledge/ledge`, answer `y` to the trust prompt, then `open -a Ledge`.
- Remove: `brew uninstall --cask ledge`. `--zap` also deletes `~/.config/ledge`, the caches, web data and preferences.
- Full clean-up: `brew untap alanjose10/ledge` and `tccutil reset All io.github.alanjose10.Ledge`. Remove the login item, and run `claude plugin uninstall ledge@ledge`.

## Known effects

- `brew uninstall` and `brew upgrade` send Quit to each app with the bundle identifier `io.github.alanjose10.Ledge`. This includes a source build. Do not install the cask on the dev Mac.
- `ScrollEventContractTests.windowlessEventGivesWindowPointAndTime` failed in some `swift test` runs on 2026-12-20 and passed in others. It is not related to distribution.

## Open checks

- [ ] On the fresh Mac, with the Edge connected: macOS asks for Input Monitoring, and touch works after the grant.
- [ ] On the fresh Mac: after `brew upgrade --cask ledge` from 0.1.0 to 0.1.1, the earlier grants are still on.

## Decision log

- 2026-12-20: Use a Homebrew cask in the personal tap `alanjose10/homebrew-ledge`, not a formula, and not the app repo as the tap.
- 2026-12-20: Do not pay for a Developer ID. Sign with the self-signed `Ledge Signing` certificate. The cask removes the quarantine flag.
- 2026-12-20: Ship arm64 only, because the x86_64 slice gives linker warnings.
- 2026-12-20: Published v0.1.0 with `release.sh --publish` from a local worktree. It installed on a fresh Mac.
- 2026-12-20: Move releases to GitHub Actions. Use two environments (`release` with a reviewer, `tap` without one), so that each release needs one approval. Remove `release.sh --publish`.
- 2026-12-20: Published v0.1.1 from the workflow. All three jobs passed. The leaf requirement is the same as in v0.1.0.
