---
title: Changelog
description: What changed in each tagged release, why it matters, and where to find the full technical detail.
section: Releases
order: 1
audience: Everyone
lastVerified: 2026-10-07
related: [guide/maintenance, security/releases]
---

Every tagged release is signed and dated. This page summarizes what changed and why; the repository's [CHANGELOG.md](https://github.com/DhanushSantosh/OutBuild/blob/main/CHANGELOG.md) carries the exhaustive per-change detail this page intentionally leaves out.

The two stable releases are archived. Their notes are available for reference.
For the current candidate, [build OutBuild from source](/start/install/#build-from-source).

## Unreleased OutBuild candidate

The candidate adds the `outbuild` command and its short form `ob`. Review the
[installation guide](/start/install/) and [first handoff walkthrough](/start/quickstart/)
for the candidate workflow.

- **Command migration.** Update scripts and MCP launch configuration to use
  `outbuild`. CLI automation should recognize the `outbuild/v1` JSON envelope.
- **Task handoffs.** Assign a recipient, pass along project context, and
  verify the signed acceptance. Acknowledged ACTIONs stay visible in
  `outbuild attention` until the recipient closes them.
- **Document edits.** Compare a document's version on update using
  `--base-version`.
- **Human approvals.** When an elevated key is enrolled, sensitive approvals
  and replacement of that key require its signature.

## v1.1.0 — "Open Frequencies" — Stable — 2026-10-07

Teams can register agent providers for a project, so an agent running through
a custom tool can use an honest identity such as `gemini-main`. The provider
list is signed project history and works with either a local or shared
authority.

**Added**

- Owners and active orchestrators can add, inspect, retire and reactivate
  providers through the CLI, MCP and TUI. Interactive agent registration can
  offer to add a missing provider first.
- The three built-in providers continue to work. Retirement blocks new agent
  registrations while existing agents remain active until managed separately.

**Security**

- Site dependencies were updated to clear new high-severity npm audit
  advisories.

Team servers apply additive PostgreSQL migration 8. Upgrade the server before
using custom providers; an older server cannot open the newer schema.
Registering a provider does not install or configure its worker adapter.

## v1.0.0 — "Pilot" — Stable — 2026-10-04

The first stable release. Every provider turn now runs under processes and
permissions the worker owns: OpenCode edits are allowed only when the policy
says so, one session can no longer approve another's request, and cancelled
or closed providers are cleaned up. From here on, breaking changes to the
public contract require a new major version.

**Breaking**

- Stop old Codex and Claude live workers and recycle their brokers before
  upgrading. Live runtimes are scoped per project, so independent projects can
  reuse runtime IDs; new workers do not adopt legacy processes, and
  `live attach --unscoped` reaches old ones.
- Codex live and Codex ACP reject `--codex-ignore-user-config` instead of
  silently ignoring it. Use the Codex exec adapter for that isolation.
- Restart OpenCode live workers to get policy enforcement. Each worker now owns
  its native server; attach with the `opencode attach` command it reports.

**Security**

- OpenCode live resets its own instance before every turn, installs restrictive
  rules that preserve native denies, and reads them back before prompting.
  Edits are allowed only in `acceptEdits`, and earlier "always" approvals do
  not carry over.
- OpenCode permission prompts are answered only for the session that owns them.
- Orchestrator-grant approvals honor their expiry; an expired grant needs a
  fresh human approval.

**Fixed**

- Cancelled or closed providers are terminated, including their child
  processes, instead of overrunning their deadline.
- Malformed agent follow-up actions are rejected instead of half-executed.
- Expired deliveries wait out their retry backoff.
- The TUI stays within the terminal on tiny resizes.
- Replacing an incompatible daemon no longer fails with `SQLITE_BUSY`.

There is no new schema migration since v0.8.2. The release targets trusted
self-hosted teams, not mutually untrusted tenants. For OpenCode live, use the
full `opencode attach` TUI (not `--mini`), leave `--session-id` unset, and
expect about ten seconds of preparation per turn. Windows Authenticode and
Apple notarization are deferred.

## Running `dev` before a release

There is no prebuilt developer channel. To run what is on `dev`, [build from source](https://github.com/DhanushSantosh/OutBuild/blob/main/CONTRIBUTING.md#build-from-source). Source builds are unsigned and are for development only; regular users install a signed release.

## Verifying a release

Every published binary is built from a tagged commit and its checksums are published alongside it. See [Verify a release](/security/releases/) for the exact steps to confirm a download matches what was actually tagged before you run it.
