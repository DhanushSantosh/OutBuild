---
title: Updates and diagnostics
description: Update the user-level installation, reconcile managed projects, inspect health, and export evidence safely.
section: User guide
order: 7
audience: Human operators
lastVerified: 2026-12-07
related: [start/install, operations/recovery]
---

OutBuild separates updating the user-level binary from reconciling a project's managed runtime. Ordinary commands perform safe reconciliation automatically.

## Update the CLI

```sh
outbuild update
```

It checks for a newer release first, then prompts to install it (`Update available: vX -> vY. Install? [y/N]`); pass `--yes` or `--non-interactive` to install without prompting, which scripts should use. The installer replaces the user-level binary once. It does not copy executables into every project. The next eligible command in a managed project checks product version, build ID, project format, cache schema, draft schema, and managed files.

## Inspect an explicit project upgrade

```sh
outbuild version
outbuild --actor owner verify
outbuild project upgrade plan
```

Record the verified head and keep the backup location. If the proposed
upgrade is compatible with your rollout plan, apply it with
`outbuild project upgrade --yes` and run `outbuild --actor owner verify`
again. With no intervening writes, the signed head should match.

The lifecycle manager plans the change, creates a backup when required, stops incompatible daemons, applies supported migrations, restarts runtime services, and verifies the result. Confirmation-required changes never apply silently.

## Diagnose before editing files

```sh
outbuild doctor
outbuild verify
outbuild attention
outbuild runtime list
outbuild invocation list
```

`doctor` detects project compatibility problems, invalid connector references, runtime/owner mismatches, foreign-host interactive endpoints, ambiguous routing, and stale delivery attempts. Follow its repair command exactly rather than modifying `.agent-comms/`.

`outbuild doctor --fix` applies bounded, routine lifecycle repairs and
attempts to recover an unavailable local daemon, then rechecks the result.
It does not approve confirmation-required migrations, change governance,
take over leases, or choose a connector on your behalf. Remaining findings
still require their documented action; an attempted repair is not success.

## Search and export

```sh
outbuild history --grep "token rotation" --all
outbuild history --limit 50
outbuild export markdown
outbuild export jsonl
```

Search and history are bounded. JSONL export preserves machine-readable event evidence; Markdown export is intended for review, not cryptographic verification.

## Roll back a binary upgrade

First check that the previous version can read the events and schema already
written. Keep a matching backup of the authoritative database and signing
material before changing managed state. In Team mode, coordinate with the
authority operator and verify the server/project pair.

For a compatible binary-only rollback, close active UI and worker sessions,
then restore the saved `outbuild.previous` or `outbuild.exe.previous` to its
original executable path. Leave the `ob` entry point beside it. Open a new
terminal, run `outbuild version`, then run `outbuild --actor owner verify`
from the project and compare the head to the one recorded immediately
before rolling back. Check the expected project data before resuming work.

If the previous binary cannot read the state, keep the current binary
available while you restore a verified pre-upgrade backup under the
project recovery procedure. Restoring a backup may discard newer writes.
For Team mode, see [Operate and recover](/operations/recovery/).
