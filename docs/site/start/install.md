---
title: Install OutBuild
description: Install a signed release on Linux, macOS, or Windows and verify that the user-level binary is active.
section: Start here
order: 2
audience: Human operators
lastVerified: 2026-09-30
related: [security/releases, guide/maintenance]
---

The installer places the CLI at user level. Existing managed projects reconcile themselves when the new binary first opens them; you do not copy a binary into every repository.

## Before installation

The commands below point at the current release ({{LATEST_TAG}}). Linux and
macOS require `curl` and Python 3; Windows uses PowerShell. No separately
installed Cosign is required: the installer verifies the tag-pinned digest of
`outbuild-verify` before using it to check the release signature (see
[Verify a release](/security/releases)).

## Linux and macOS

```sh
curl -fsSL "https://raw.githubusercontent.com/DhanushSantosh/AgentComms/main/install.sh" | OUTBUILD_VERSION={{LATEST_TAG}} sh
```

The default destination is `~/.local/bin/outbuild`. For default installs on
macOS with zsh, the installer in the current source tree adds `~/.local/bin`
to your interactive shell through `.zshrc`. Open a new Terminal tab or run
`source "${ZDOTDIR:-$HOME}/.zshrc"` to pick up the change.

If you installed an older release, use a different shell on macOS, or use
Linux, add the install directory to your shell's `PATH`. For the default
directory, the shell command is `export PATH="$HOME/.local/bin:$PATH"`.
Use your custom directory if you set `OUTBUILD_INSTALL_DIR`.

## Windows PowerShell

```powershell
Invoke-WebRequest "https://raw.githubusercontent.com/DhanushSantosh/AgentComms/main/install.ps1" -OutFile install.ps1
.\install.ps1 -Version {{LATEST_TAG}}
```

The default destination is `%LOCALAPPDATA%\Programs\OutBuild`. The installer adds that directory to the user `PATH` when needed.

## Confirm the active build

Open a new terminal and run:

```sh
outbuild version
outbuild update
```

The current release installer also places `ob`, a shorter synonym for `outbuild` (`ob version` and `ob tui` work identically). The commands in these docs use the full name for clarity. If you manually replace a Windows dev binary instead of running the installer, keep `ob.cmd` beside `outbuild.exe` or recreate it as described in [Build from source](https://github.com/DhanushSantosh/AgentComms/blob/dev/CONTRIBUTING.md#build-from-source).

Installation preserves the previous binary as `outbuild.previous` or `outbuild.exe.previous`. Release assets are checked against SHA-256 and a Sigstore bundle before replacement. Running the installer again upgrades in place; once installed, running `outbuild update` is the faster way to pick up a new release than re-running the installer -- it checks first and prompts before installing, or pass `--yes` to skip the prompt.

## Installing a different release

Standalone installers deliberately do not resolve mutable `stable` or `preview` channels — the commands above always target one exact, protected tag. To install an older release or a preview instead of the current one, pick its tag from the [release page](https://github.com/DhanushSantosh/AgentComms/releases) and substitute it for `{{LATEST_TAG}}` in either command above.

## Build from source

Want `dev`'s current tip rather than a numbered release — to try something not out yet, or to run a binary you built yourself instead of trusting a download? No installer, no signature to verify, just Go:

```sh
git clone https://github.com/DhanushSantosh/AgentComms.git OutBuild
cd OutBuild
git switch dev
version="$(git describe --tags --abbrev=0 | sed 's/^v//')-dev"
go build -ldflags "-X github.com/DhanushSantosh/AgentComms/internal/app.Version=$version -X github.com/DhanushSantosh/AgentComms/internal/buildinfo.Version=$version" -o ./bin/outbuild ./cmd/outbuild
./bin/outbuild version
```

`./bin/outbuild` is a working binary built from the checked-out `dev` commit. It has no verifiable release signature of its own -- it wasn't produced by the signed release process -- but `outbuild update` is present and functional even here: it checks against and can replace this binary with an actual signed release, verified the same way the installer verifies one. For Windows PowerShell build commands and the optional `ob.cmd` shim, see [CONTRIBUTING.md](https://github.com/DhanushSantosh/AgentComms/blob/dev/CONTRIBUTING.md#build-from-source).
