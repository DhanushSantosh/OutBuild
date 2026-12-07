---
title: Install OutBuild
description: Install a signed release on Linux, macOS, or Windows and verify that the user-level binary is active.
section: Start here
order: 2
audience: Human operators
lastVerified: 2026-12-07
related: [security/releases, guide/maintenance]
---

The installer places the CLI at user level. Existing managed projects reconcile themselves when the new binary first opens them; you do not copy a binary into every repository.

## Before installation

Use a published release that includes the OutBuild executable and matching
verifier assets. The download page may still show the previous release while
the OutBuild candidate is in review. Use [Build from source](#build-from-source)
to try a checked-out candidate.

Linux and macOS require `curl` and Python 3. Windows uses PowerShell. The
installer checks the verifier's tag-pinned digest before using it to verify
the release signature. See [Verify a release](/security/releases/).

## Linux and macOS

```sh
curl -fsSL "https://raw.githubusercontent.com/DhanushSantosh/AgentComms/main/install.sh" | OUTBUILD_VERSION={{LATEST_TAG}} sh
```

The default destination is `~/.local/bin/outbuild`. On macOS, the default install adds `~/.local/bin` to interactive zsh's PATH when needed. Open a new Terminal window. For another shell or a custom directory, add the install directory to that shell's PATH.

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
ob version
```

The current release installer also places `ob`, a shorter synonym for `outbuild` (`ob version` and `ob tui` work identically). The commands in these docs use the full name for clarity. If you manually replace a Windows dev binary instead of running the installer, keep `ob.cmd` beside `outbuild.exe` or recreate it as described in [Build from source](https://github.com/DhanushSantosh/AgentComms/blob/dev/CONTRIBUTING.md#build-from-source).

Installation preserves the previous binary as `outbuild.previous` or `outbuild.exe.previous`. Release assets are checked against SHA-256 and a Sigstore bundle before replacement. Running the installer again upgrades in place; once installed, running `outbuild update` is the faster way to pick up a new release than re-running the installer -- it checks first and prompts before installing, or pass `--yes` to skip the prompt.

## Upgrade an existing installation

For a project already initialized with OutBuild, use `outbuild project upgrade plan` and `outbuild verify` to inspect the state before upgrading. Follow [Updates and diagnostics](/guide/maintenance/) for backups and rollback. A project from before the OutBuild cutover needs a local data and credential transfer before you open it with OutBuild.

## Installing a different release

Standalone installers deliberately do not resolve mutable `stable` or `preview` channels — the commands above always target one exact, protected tag. To install another OutBuild release, pick its tag from the [release page](https://github.com/DhanushSantosh/AgentComms/releases) and substitute it for `{{LATEST_TAG}}` in either command above.

## Build from source

From a source checkout that contains `cmd/outbuild`, build and inspect the local binary with Go:

```sh
version="$(git describe --tags --abbrev=0 | sed 's/^v//')-dev"
go build -ldflags "-X github.com/DhanushSantosh/OutBuild/internal/app.Version=$version -X github.com/DhanushSantosh/OutBuild/internal/buildinfo.Version=$version" -o ./bin/outbuild ./cmd/outbuild
./bin/outbuild version
```

`./bin/outbuild` comes from your current checkout. For a signed build, use the release installer above. For Windows PowerShell build commands and the optional `ob.cmd` shim, see [CONTRIBUTING.md](https://github.com/DhanushSantosh/AgentComms/blob/dev/CONTRIBUTING.md#build-from-source).
