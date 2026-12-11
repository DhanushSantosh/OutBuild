# RFC 0052: Scoped registration grants

## Status and owners

- Status: accepted, option B (owner, 2026-12-11)
- Author: claude (restructure R6, 2026-12-11)
- Builds on: RFC 0051 (launch-bound agent identity)
- Closes: R2 findings L1 (activation half), L3, and fix 3's decision

## Problem

The R2 trial found two things about how an agent joins a project:

1. **Agents activated themselves as the owner.** In the trial, agents that
   could read the owner's everyday key signed `agent activate` for
   themselves, 59–100 ms after registering. RFC 0051 now stops that on the
   client: an agent process refuses to sign as a human. But the key itself
   is still in the user's keychain (or `OUTBUILD_CREDENTIAL_DIR`), and any
   process running as that user can read it. The client check is a guard
   rail, not a boundary.
2. **Activation hands the agent no policy.** The agent has to guess its
   role and scope, then ask a human to run a command for it. There is no
   way for the owner to say "this agent joins as IMPLEMENTER with scope
   `internal/x`" in advance.

How it works today:

- `agent.register` is open: anyone can register a new ID, signed by its own
  new key. The principal starts PENDING.
- `agent.activate` is an elevated action: only the owner or an active
  orchestrator may sign it. Activating someone as ORCHESTRATOR also needs
  the signer's passphrase-protected elevated key (`agent elevate-key`).
- Every other activation is signed with the owner's everyday key.

## Requirements (from the R6 scope)

1. The owner issues a grant that names one agent ID, its role and its scope.
2. The grant is single-use and expires on a timer.
3. The agent redeems it itself: it registers and activates in one step,
   signed by its own new key. The grant is used up at that moment.
4. The owner's key is never loaded during agent onboarding, proven by a test.
5. Existing projects need nothing from the owner beyond issuing grants.

## Design: grant and join

### Owner side

```
outbuild agent grant --id codex-2 --role IMPLEMENTER --scope internal/x [--expires 30m]
```

- Signs a new `agent.grant` event: agent ID, role, scope, expiry (default
  30 minutes, at most 24 hours) and the SHA-256 hash of a random 32-byte
  join secret. Only the hash goes in the log.
- Prints a launch line the owner pastes into the agent's terminal:
  `export OUTBUILD_ACTOR=codex-2 OUTBUILD_PROJECT_ID=… OUTBUILD_JOIN_TOKEN=…`.
- The same rules as activation decide who may grant: the owner or an active
  orchestrator. A grant can't confer OWNER or ORCHESTRATOR; orchestrators
  are still made with `agent activate` and its HUMAN approval.
- `outbuild agent grant --revoke --id codex-2` withdraws an unused grant.

### Agent side

```
outbuild agent join          # reads OUTBUILD_JOIN_TOKEN, or --token
```

- Generates the agent's own key, stores it, and signs one `agent.join` event
  with that new key. The payload carries the public key and the join secret.
- The validator accepts it only if a grant for that exact ID exists, is
  unused and unexpired, and the secret hashes to the stored hash. The ID
  must also pass the provider rules (RFC 0039/0050).
- Projection registers the principal as ACTIVE with the granted role and
  scope, and marks the grant USED. A second join with the same secret fails.
- The join never reads any credential except the one it just generated.
  This is requirement 4, and the test enforces it with a credential store
  that fails if anything other than the new agent's key is read.

The secret is in the log after the join, but by then the grant is used and
the secret is worthless. Before the join, only the person who received the
launch line has it, so another process can't take the ID first.

### What stays

- `agent register` + `agent activate` keep working, so nothing breaks. The
  docs and onboarding point to grants instead.
- Existing ACTIVE agents are untouched. PENDING agents can still be
  activated, or the owner can revoke them and issue a grant.
- Team mode uses the same two events. Carrying the Team endpoint and token
  in the grant (R2 L8) is left for R7.

## Decision: the key boundary (R2 fix 3) — option B

Grants remove the reason for agents to touch the owner's key. They don't
stop a process that reads the key anyway. Three options:

### A. Grants only

The owner's everyday key stays as it is. The protection is RFC 0051's
client check plus grants removing the need.

- Cost: none for the owner.
- Gap: a process that reads the keychain item directly, or an unmarked
  wrapper, can still issue itself a grant or activate itself.

### B. Governance needs the elevated key (recommended)

`agent.grant`, `agent.activate`, `agent.suspend`, `agent.revoke` of others,
`agent.rename`, `project.settings.update` and provider changes all require
the signer's elevated (passphrase) key, not only the ORCHESTRATOR cases as
today. Ordinary work (tasks, messages, documents) keeps the everyday key.

- Cost: the owner types the passphrase when granting or changing who is in
  the project. That is a few times per project, not per task.
- Gain: an agent that reads the owner's everyday key can still post as the
  owner, but it can't grant, activate, promote or remove anyone. That is
  the privilege escalation the trial actually found.
- Migration: an owner without an elevated key is told to run `outbuild
  agent elevate-key` the first time they grant. Orchestrator agents that
  activate others would need an elevated key too; in practice that is the
  owner's job, and the error says so.

### C. Owner's everyday key behind a passphrase or OS prompt

Encrypt the owner's everyday key, or use a keychain ACL that prompts.

- Gain: closes the impersonation gap as well.
- Cost: a prompt on every owner write, or a background unlock agent with
  its own lifetime and security story. Keychain ACLs that prompt aren't
  portable to Linux or Windows, and go-keyring on macOS goes through the
  `security` tool, which can't scope ACLs per caller.
- Too heavy for this phase; it fits a later hardening pass if B isn't
  enough.

## Tests (exit criteria)

- Grant then join: the agent is ACTIVE with the granted role and scope,
  signed only by its own key; the grant is USED.
- The join loads no credential but the new one (spy credential store).
- Rejected joins: wrong secret, expired, already used, revoked grant, ID
  mismatch, unknown provider, an ID that already exists.
- Only the owner or an orchestrator can grant; no grant confers OWNER or
  ORCHESTRATOR; every grant is classified as needing the elevated key.
- Replay: the new events verify and project identically on the Personal
  and Postgres authorities; old logs replay unchanged.
- An end-to-end run in a scratch project: owner grants from a plain
  terminal, an agent-marked process joins with the launch line.

## Implementation notes (2026-12-11)

- The owner chose "strict once a key is set": the governance list above
  needs the elevated key whenever the signer has registered one, which is
  how the elevated key already worked. A signer without one keeps the
  everyday key, so headless setups and CI keep working (the passphrase can
  only be typed in a real terminal). Acting on yourself stays on the
  everyday key.
- Revoking any other principal is now elevated, not only orchestrators and
  humans. Rotating another principal's key is included, since replacing a
  key takes the identity over.
- Grants live in `State.Grants` and a new Postgres `grants` table (schema
  migration 9, additive). Old logs replay unchanged.
- The TUI asks for the passphrase on revoke only when the actor has an
  elevated key. Its other governance actions without a passphrase field
  point to the CLI when one is needed.

## Review changes (codex, 2026-12-11)

- The join stores the agent's new key before sending the event, so a
  credential-store failure sends nothing and leaves the grant unused. A
  retry reuses the stored key; if an earlier attempt committed without
  reporting back, the retry reports the agent as already joined.
- An unused grant reserves its ID: plain `agent register` of that ID is
  refused until the grant is used, withdrawn or expired.
- Withdrawing a grant needs the elevated key, like issuing one.
- Round 2: key creation for a join runs under a per-agent cross-process
  lock (`identity.LockCredential`), so concurrent joins share one key. A
  join is reported as "already joined" only when the principal is an AGENT
  whose grant is USED and whose key matches the stored one; anything else
  existing (the owner, an agent registered without a grant) is refused.
- Round 3: a join for an existing principal checks project state first
  (an AGENT whose grant is USED) and reads that agent's stored key only
  when it is eligible, so a refused join never reads the owner's or any
  human's credential.
