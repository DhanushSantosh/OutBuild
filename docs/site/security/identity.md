---
title: Identity and authority
description: Understand actor credentials, roles, scopes, elevated keys, and the difference between identity and runtime presence.
section: Security and trust
order: 1
audience: Security reviewers
lastVerified: 2026-10-01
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

Keys live in the platform credential store, not project history. A command signs as one actor, chosen in this order:

1. **Launch binding.** An agent process started with both `OUTBUILD_ACTOR` and `OUTBUILD_PROJECT_ID` set resolves and signs only as that actor. `--actor` naming anyone else, `--profile` and `profile use` `profile use`, `profile relocate` and `profile remove-project` are refused, and every write in another project is refused. `outbuild agent env --id <agent-id>` prints the variables.
2. **`--actor`.** Succeeds only with the matching credential.
3. **Primary profile.** Set with `outbuild profile use`. It can only name a human principal, and an agent process can't change it.
4. **Project owner.** The default for an ordinary terminal.

An agent process that isn't launch-bound must pass `--actor` on every write. If it carries an agent tool's marker variable (`CLAUDECODE`, `CLAUDE_CODE_SESSION_ID`, `CODEX_THREAD_ID`, `OPENCODE`, `OPENCODE_SESSION_ID`, `AI_AGENT`) or serves MCP, a write that would fall through to the owner is refused. In every agent process the signer must be a registered agent, never a human.

New agents join with an owner-issued grant (`outbuild agent grant`, then `outbuild agent join` in the agent's process). The join is signed only by the agent's new key, so onboarding never loads the owner's key. The grant is single-use, expires, records only a hash of its token, and can't confer OWNER or ORCHESTRATOR. See RFC 0052.

These rules stop accidents and misconfiguration. They are not a boundary against a process that deliberately reads another key from the same user's credential store. See RFC 0051.

## Elevated keys

A human principal may register a second passphrase-encrypted key. Argon2id and AES-256-GCM protect the local key material. The passphrase is never written to disk.

Once you register an elevated key, every change to who is in the project or how it is governed is signed with it: inviting an agent (`agent grant`), activating, suspending, renaming, rotating the key of or revoking another principal, project settings, provider changes, human-tier approvals, and deleting a revoked principal. Acting on yourself (rotating your own key, revoking yourself) and ordinary work keep the everyday key. Without an elevated key these actions use the everyday key, so scripts and CI keep working; register one with `outbuild agent elevate-key` to protect them. See RFC 0052. Do not type the passphrase into an agent chat.

Permanently deleting an entire project (`outbuild project delete`) also requires elevated signing, but is stricter than every action above: OWNER-only rather than owner-or-orchestrator, with no `--non-interactive` or MCP path at all, and no automatic backup. It destroys the local runtime, and in service mode the project's full row set on the shared authority too. See RFC 0020.

## Key history

Rotation preserves public-key history and boundaries. Newly committed events store the fingerprint of the exact verified actor key inside the event hash. If an ID is later reused after deletion, fingerprints keep both occupants distinguishable.
