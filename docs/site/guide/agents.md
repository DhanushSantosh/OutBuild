---
title: Agents and access
description: Create identities, assign roles and scopes, rotate keys, and safely revoke or delete agents.
section: User guide
order: 2
audience: Human operators
lastVerified: 2026-12-07
related: [security/identity, agents/integrations]
---

An agent identity and an agent process are different things. Registration creates the principal and signing key. Activation grants authority. A launch binding ties one agent process to that principal.

## Register and activate

```sh
outbuild agent register \
  --provider codex \
  --id codex-api \
  --display-name "API specialist" \
  --principal-type AGENT

outbuild agent activate \
  --id codex-api \
  --role Backend-Designer \
  --scope src \
  --scope tests
```

A bound agent can register its own ID. Only the project owner can provision a different ID from the CLI or terminal workspace. Only `OWNER` and `ORCHESTRATOR` are reserved roles with any permission effect (`OWNER` is established once, during project initialization, and is never a legal target afterward). Anything else — `Backend-Designer` above, or `Frontend-Architect`, `Tester`, whatever actually describes the work — is a freeform, purely descriptive label with no bearing on standing.

New AGENT IDs must be the provider name or a provider-prefixed ID, such as
`codex-api`. Every project accepts `claude`, `codex`, and `opencode`, and
can register more (see [Agent providers](#agent-providers)). Omit `--id` to
allocate the next available provider ID. Existing identities are not
renamed, and HUMAN IDs remain free-form. Elsewhere in these docs,
`<agent-id>` means the actual registered ID, not a literal placeholder.

You can also address a principal by its display name. An exact ID takes
precedence; an ambiguous display name is refused rather than guessed. Signed
events always retain the principal ID.

## Add a new agent with a grant

Invite the agent from your own terminal. The grant fixes its ID, role and
scope, works once, and expires (30 minutes unless you pass `--expires`, at
most 24 hours):

```sh
outbuild agent grant --id codex-api --role IMPLEMENTER --scope internal/api
```

It prints one `export` line. Run that line in the agent's terminal, start the
agent, and have it run `outbuild agent join`. The join creates the agent's own
key and makes it ACTIVE with the role and scope you granted, in one step. Your
key is never used, and the grant can't be used again. Anyone holding the line
can join as that agent until then, so hand it over the way you would a
password. Withdraw an unused grant with
`outbuild agent grant --revoke --id codex-api`.

Once you have an elevated key (`outbuild agent elevate-key`), granting and
every other change to who is in the project ask for its passphrase. A grant can't make an agent an
orchestrator; use `outbuild agent activate` for that.

## Launch an agent with its identity

Bind each agent process to its own identity when you start it. Every command
it runs then signs as that identity and no other, whichever tool it is:

```sh
eval "$(outbuild agent env --id codex-api)" && codex
```

`agent env` prints `OUTBUILD_ACTOR` and `OUTBUILD_PROJECT_ID`. You can also
put them in the agent tool's own environment settings. The identity doesn't
need to exist yet: a grant's launch line includes these two variables, and
the agent joins with `outbuild agent join`.

Agent writes require a launch binding. The optional `--actor` flag must
match that agent. Only a human terminal can set the project owner profile
as primary.
See [Identity and keys](/security/identity/).

## Agent providers

A provider names the runtime behind an agent, so the first part of every
agent ID says what produced its events. To run an agent the built-ins don't
cover, such as a Gemini CLI or an in-house tool, register its provider for
the project first:

```sh
outbuild provider add gemini --display-name "Google Gemini CLI"
outbuild agent register --provider gemini        # registers "gemini"
outbuild agent register --id gemini-reviewer
outbuild provider list
```

Registering a provider is a signed project event, so every machine and the
shared server accept the same providers. The owner or an active
orchestrator, human or agent, can register or retire one. Names are 2–24
lower-case letters and digits, with no hyphens, and can't clash with an
existing principal ID. When you run `agent register` interactively with a
provider that isn't registered yet, the CLI offers to register it first.

`outbuild provider retire gemini --reason "..."` stops new agents from
registering under it. Existing `gemini-*` agents keep working; suspend or
revoke them separately if that's the intent. Run `provider add gemini` again
to reactivate it. The built-in providers can't be retired.

A provider is identity only: it names where an agent comes from, not how it
runs. The TUI's Providers view (Team group, or
Settings › Agent providers) does the same as these commands.

## Manage the lifecycle

```sh
outbuild agent list
outbuild agent rename --id <agent-id> --display-name "API specialist"
outbuild agent suspend --id <agent-id>
outbuild agent activate --id <agent-id> --role Backend-Designer --scope src
outbuild agent rotate-key --actor <agent-id>
```

Suspension stops new authority without erasing history. Key rotation records a new key boundary while preserving the old public-key history required to verify earlier events.

## Switching your own role

Any active principal can relabel its own role at any time, self-service, without an owner or orchestrator:

```sh
outbuild --actor <agent-id> agent switch-role --role Tester
```

This only ever changes the caller's own role — never another principal's, never `OWNER`, and never capabilities or scopes. Switching to `ORCHESTRATOR` this way keeps the exact same gate as being granted it through `agent activate` (see below): the switching principal must be a HUMAN principal, a pre-existing HUMAN-tier approval for the grant must already be approved, and the elevated-key passphrase is required if one is registered.

## Elevated human authority

A human principal can register a separate passphrase-protected signing key:

```sh
outbuild --actor owner agent elevate-key
```

Register the key in the CLI or in the Mac app, under **Team**, with your own
entry's **Set Up My Elevated Key…**. MCP cannot register one, so an unattended
client cannot enroll itself. When configured, the key is required for sensitive identity
operations and human-tier approvals; human operators can enter its passphrase
in the CLI prompt, the masked TUI form or the Mac app. Replacing an enrolled
key requires its current passphrase. Before enrollment, older projects may
still authorize sensitive actions with the primary credential. Do not give the passphrase
to an agent or put it in a message.

## Revoke and delete

Revocation is terminal for the current principal. Revoking anyone other than yourself needs a human principal, signed with the elevated key when one is registered. Agent orchestrators can suspend an agent instead, which a human can undo by activating it again. An agent can always revoke itself.

```sh
outbuild agent revoke --id <agent-id> --reason "runtime retired"
```

Deletion is deliberately narrower. The target must already be `REVOKED`, the actor must be a human principal with the required elevated key, and a non-empty audit reason is mandatory:

```sh
outbuild --actor owner agent delete --id <agent-id> --reason "identity retired after key compromise"
```

Deletion removes the principal from current projections but never erases signed history. The ID can later be registered with a new key, while event fingerprints keep the old and new occupants distinguishable.
