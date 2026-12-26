# Security policy

Ledge is a personal project with one maintainer. The maintainer reads reports as time allows. There's no guaranteed response time and no promised date for a fix.

## Report a vulnerability

Please don't open a public issue for a vulnerability. Use GitHub's private vulnerability reporting instead:

[Report a vulnerability](https://github.com/alanjose10/ledge/security/advisories/new)

The report isn't public. Say which version of Ledge and of macOS you use, what an attacker needs to begin with, the steps, and what happens. Remove private data such as tokens, event titles and the commands in your layout.

## Supported versions

Only the [latest release](https://github.com/alanjose10/ledge/releases/latest) gets fixes. A fix comes in a new release, and older releases get no patches.

## Scope

The [Security](README.md#security) section of the README describes the model, and [State](README.md#state) lists the rules for topics. The short version:

- Ledge has no network port. `ledgectl` talks to the app through a local Unix socket that only your user can open.
- `layout.json` is trusted like code. Its buttons can run shell commands and send keystrokes, so a process that can write that file can already run code as your user.
- Releases are self-signed and not notarized by Apple, and the Homebrew cask removes the quarantine flag at install time.

A way around a rule in those sections is in scope. Examples are a socket request that does something the README says the socket can't do, or a page in a web tile that reaches the app.

Behavior that the README describes as intended isn't a vulnerability. That includes anything that first needs write access to `layout.json`, and the removal of the quarantine flag by the cask. If you think one of those choices is wrong, a normal issue is the right place.
