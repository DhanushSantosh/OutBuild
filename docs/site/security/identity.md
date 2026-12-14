---
title: Identity and authority
description: Understand actor credentials, roles, scopes, elevated keys, and the difference between identity and runtime presence.
section: Security and trust
order: 1
audience: Security reviewers
lastVerified: 2026-12-14
related: [guide/agents, security/integrity]
---

Every mutation begins as a canonical command envelope signed by the actor. The envelope binds project ID, actor ID, command type, entity ID, payload hash, idempotency key, and issuance time.

## Principals, roles, and scopes

Principals are `HUMAN` or `AGENT`. Principal type describes who the identity represents; role describes current authority.

Only two role values carry any permission effect:

| Role | Purpose |
|---|---|
| `OWNER` | Project bootstrap authority; assigned exactly once, at project creation, and never a legal target again — cannot be revoked, suspended, or switched away from itself. |
| `ORCHESTRATOR` | Govern ordinary cross-agent coordination and policy. Granting it requires a HUMAN signing actor, a pre-approved HUMAN-tier approval for the target, and elevated signing when configured. The target may be an AGENT. Self-switching requires the caller itself to be HUMAN. |

Any other role is a freeform, purely descriptive label a principal chooses for itself (`Frontend-Architect`, `Tester`, ...) — it carries no permission effect, and any active principal may change its own at any time, self-service, via `agent switch-role`/`agent_switch_role` (never `OWNER`, never another principal's role, never touching capabilities or scopes).

Scopes bound the resources an actor may claim or affect. A command must satisfy identity, role, scope, state transition, and any approval requirement.

## Credential resolution

Keys live in the platform credential store. The CLI, terminal workspace and Mac app use the project owner for human sessions. A saved profile for another human or agent cannot replace the owner. The owner can manage agents without using their signing keys.

Every agent write requires both `OUTBUILD_ACTOR` and `OUTBUILD_PROJECT_ID`. Launch each agent in a separate process with the values printed by `outbuild agent env --id <agent-id>`. MCP and recognized agent processes without a binding cannot write. A binding to the owner or another project is refused.

`--actor` only confirms the session identity. The deprecated `--profile` flag can only name the matching owner profile in a human session. The history command's local actor filter still searches events by any participant.

New agents join with an owner-issued grant (`outbuild agent grant`, then `outbuild agent join` in the agent's process). The join is signed only by the agent's new key, so onboarding never loads the owner's key. The grant is single-use, expires, records only a hash of its token, and can't confer OWNER or ORCHESTRATOR. See RFC 0052.

These rules stop accidents and misconfiguration. They are not a boundary against a process that deliberately reads another key from the same user's credential store. See RFC 0051.

## Keychain protection on macOS

On macOS a person can lock their own signing key so that no app reads it without their Keychain password. Run `outbuild profile protect` once in your own shell and confirm the macOS dialog. `outbuild profile protect --check` reports the state without changing anything. Replacing a protected key keeps the lock.

Agent keys are not locked. Agents sign unattended, and an agent's key can do only what that agent's role and scopes allow, with every event recorded under its name. `profile protect` refuses agent identities.

### Signing sessions

With a locked key, every command that signs as you would otherwise ask for your Keychain password. To sign without a prompt for each action, unlock a signing session:

- `outbuild profile unlock` reads your key once, which shows one Keychain dialog, and hands it to the project's local daemon. Choose **Allow**, never **Always Allow**, which would remove the lock for good.
- Until the session ends, the daemon signs for you: the CLI, the TUI, MCP and the Mac app all use it. The daemon keeps the key in memory only.
- The session ends after 30 minutes by default (`--for 2h` sets another limit, at most 12 hours), when you run `outbuild profile lock`, or when the daemon stops, which it does after 30 minutes without OutBuild activity. The next signature after that asks for your password again.
- `outbuild profile unlock --check` shows whether a session is open and until when.

While a session is open, any program running under your macOS account can reach the daemon and have it sign as you, as with `sudo` or `ssh-agent`. Agent processes started with `OUTBUILD_ACTOR` cannot sign as you through `outbuild` itself. Changes that need your elevated key still ask for its passphrase every time, so a session never covers inviting or removing agents, human-tier approvals, project settings or deleting the project.

### What a stolen agent key can do

Agents share your OS account, so a process that deliberately reads an agent's stored key can sign as that agent. What it can then do is limited to that agent's role and scopes, and every event is recorded under that agent's name. An agent orchestrator keeps only governance that can be undone: granting, activating, suspending and renaming agents, and approvals below the human tier. Revoking another principal, deleting one, changing project settings, granting the orchestrator role and human-tier approvals need a human. Rotating another principal's key is refused for everyone.

The lock is available only in builds compiled with cgo on macOS, such as a local build from source. Release binaries are built without cgo: there, `profile protect` reports that it is unavailable and keys are saved without the lock. Signing sessions work in every build. For a hard boundary between signers, run each one under a separate OS account or on a separate machine.

## Elevated keys

A human principal may register a second passphrase-encrypted key. Argon2id and AES-256-GCM protect the local key material. The passphrase is never written to disk.

Once you register an elevated key, every change to who is in the project or how it is governed is signed with it: inviting an agent (`agent grant`), activating, suspending, renaming, rotating the key of or revoking another principal, project settings, provider changes, human-tier approvals, and deleting a revoked principal. Acting on yourself (rotating your own key, revoking yourself) and ordinary work keep the everyday key. Without an elevated key these actions use the everyday key, so scripts and CI keep working; register one with `outbuild agent elevate-key` to protect them. See RFC 0052. Do not type the passphrase into an agent chat.

Permanently deleting an entire project (`outbuild project delete`) also requires elevated signing, but is stricter than every action above: OWNER-only rather than owner-or-orchestrator, with no `--non-interactive` or MCP path at all, and no automatic backup. It destroys the local runtime, and in service mode the project's full row set on the shared authority too. See RFC 0020.

## Key history

Rotation preserves public-key history and boundaries. Newly committed events store the fingerprint of the exact verified actor key inside the event hash. If an ID is later reused after deletion, fingerprints keep both occupants distinguishable.
