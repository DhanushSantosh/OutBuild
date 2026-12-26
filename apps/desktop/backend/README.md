# Shared backend and capability parity

The desktop apps, CLI and MCP use the same project service, local daemon,
Personal authority and Team authority. The native clients use the official OutBuild
CLI as their current process adapter. Keep business rules in the Go core so
every entry point sees the same identity, policy, event preconditions, error
codes, receipts and verified state. A future typed desktop adapter must call
those same entry points and pass the same acceptance fixtures.

The native frontends own screens, input, navigation, confirmation presentation,
accessibility and assets. They pass typed, bounded operations to the adapter.
They keep signing keys out of the app and never implement their own role, scope,
elevation, signing or event-history rules.

The macOS app may collect an elevated-key passphrase, only to answer a prompt from
the CLI over a private pseudo-terminal
([RFC 0054](../../../docs/rfcs/0054-mac-app-full-control.md)). It never stores the
passphrase or passes it as an argument or environment variable. It clears the field
on submit, on cancel and when the project changes.

## Coverage gate

`coverage.json` classifies every currently documented CLI command. It is an
access plan. For the Mac app it also records where each command lives, or why the
app leaves it out. Run the checks from the repository root:

```sh
go run ./cmd/outbuild-docgen --check
python3 apps/desktop/backend/check_coverage.py
```

The check compares the plan to the generated public command tree and fails if
a command is missing, duplicated, stale, or tied to a different protocol
version, or if it has neither a Mac location nor a reason. This proves that a
decision exists for each command. It does not prove that the control works; the
app's tests cover that. Pass `--cli /absolute/path/to/outbuild` to check that the
candidate binary exposes each path in its help output and command catalog.

The Mac app does everything through its own controls. It never opens Terminal and
does not show CLI commands
([RFC 0054](../../../docs/rfcs/0054-mac-app-full-control.md)). When CLI advice names a
command, `AppWording.swift` names the matching control instead. The one exception is
an agent's invitation line, which belongs in that agent's own terminal.
`NoTerminalTests.swift` enforces this.

| Access method | Client behavior |
| --- | --- |
| Request | Use structured argument lists and the versioned CLI envelope. Preserve the error code and exit status. Supply an explicit project and profile for writes. |
| Privileged | Preserve the core's existing conditional elevation, approval and destructive-action rules. Collect a passphrase only when the CLI asks for one. Verify denial without authorization as well as the successful path. |
| Stream | Present updates from the existing process or stream. Handle reconnect, cancellation, missed updates and cursor recovery. |
| Terminal or process | These commands belong to a terminal or another program. Leave them out of the native apps and record the reason. |
| Navigation | Keep command groups discoverable as workflows. Groups do not add independent backend operations. |

## Workspace snapshot

The CLI command `outbuild workspace --json` and the MCP `workspace` tool
return the same typed view from one authority read. It includes the resolved
actor, integrity metadata, agent summaries, current work, pending approvals,
and the actor's unresolved ACTIONs. The CLI `attention` command uses the same
recipient projection. Profile discovery stays local to the desktop and CLI.
The macOS client supports the previous local CLI through its existing
`status` and `attention` calls when the binary has no workspace command.

## Parity acceptance

For each workflow run the CLI and native adapter against disposable Personal
and Team projects. Compare setup, role/scope and elevation rejection, state
observed through both interfaces, signed event and signer, conflict behavior,
offline behavior, and recovery. Test long-running commands through their
actual lifecycle. Use the same fixtures across macOS, Windows and Linux.
Record implementation and evidence per platform before marking parity
complete.

The integrated macOS preview has passed the native fixture in Personal mode
and Team mode against a disposable PostgreSQL authority. The fixture covers
project attach and switching, explicit profile selection, workspace parity
between the CLI and MCP, signed ACTION acknowledgement, task creation, and
history verification. Additional disposable-project tests cover HUMAN approval
denial without an interactive signer, successful approval through an interactive
CLI, Team outage recovery, and watch lifecycle. The fixture also creates a signed
task as the project owner. Windows and Linux are Coming Soon.
