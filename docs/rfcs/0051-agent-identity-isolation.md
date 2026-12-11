# RFC 0051: Agent identity isolation

## Status and owners

Accepted, 2026-12-11, by the owner: option B as written ("Option B as
written"). Restructure phase R5. Author: claude, at the
owner's direction ("only profile ID can be active at a time (which I prefer
to the owner ID primarily)"; agent profile IDs must never be selectable as
the workspace's primary ID). Replaces RFC 0016 (session-scoped active actor)
and the session-binding approach of `aff855a`.

## Problem

An OutBuild command signs as whichever actor it resolves. Resolution today
walks seven tiers in `identity.ResolveActor`:

1. `--actor`
2. `--profile`
3. `OUTBUILD_ACTOR`
4. the host label in `OUTBUILD_HOST_LABEL`
5. a per-provider-session active profile (RFC 0016)
6. the machine-wide active profile
7. the project owner

`configureSigner` then refuses some signatures, but only when it recognises
an agent session. It recognises two: Claude Code (`CLAUDE_CODE_SESSION_ID`)
and Codex (`CODEX_THREAD_ID`).

R2 measured what this does in practice (`docs/audit/r2-agent-lifecycle.md`):

- **L1.** Agents signed as the owner, and the ones that did, did it to
  activate themselves. Any provider other than Claude and Codex is treated
  as a human terminal, so nothing stops it.
- **L2.** OpenCode ran `profile use <project>:opencode`. That moved the
  machine-wide default to an agent, and the owner's next plain command was
  refused as ambiguous.
- **L5.** Three agents chose three different selection methods (`--profile`,
  `--actor`, `profile use` then `--actor`). Unsigned reads silently showed
  the owner's view.

This machine today has 23 profiles across 9 projects (up to 6 in one
project). It has no host-labelled profiles, no entries in RFC 0016's
per-project session table, and 3 stale legacy session entries. Tiers 4 and 5
are effectively unused.

Session detection cannot scale. Each provider exposes different variables:

- Claude: `CLAUDE_CODE_SESSION_ID`, `CLAUDECODE`.
- Codex: `CODEX_THREAD_ID`.
- OpenCode: sets `OPENCODE=1`, `OPENCODE_SESSION_ID` and `AI_AGENT=opencode`
  in the shells it runs, but OutBuild never checked them.

A new provider means a new detector, and an agent the detector misses is
treated as the human.

## Requirements

1. The owner's identity is the workspace's only primary profile. An agent
   profile can never become it, by any command.
2. Every agent signs as its own ID and only its own ID, for its whole run.
3. Nothing an agent does can change which identity a human, or another
   agent, resolves to.
4. One way to select an identity, not three.
5. No new launcher, daemon, or per-provider integration to maintain. R4 just
   removed those.

Out of scope here: making the owner's everyday key unreadable by agent
processes. Every key sits in the same user keychain, so a client-side rule
can stop accidents and misconfiguration, but not a process that deliberately
loads another key. Closing that is R6 (fix 3 in R2), together with
registration grants.

## Options

### A. Explicit `--actor` on every agent write

Agents must pass `--actor <own-id>` on every write. Ambient resolution for a
write lands only on the owner. The signer refuses an owner signature
whenever any agent marker is present.

- **For:** No new mechanism. It is the convention agents follow today
  (`AGENTS.md`).
- **Against:** It depends on the agent remembering, on every call. A
  forgotten flag still falls through to the owner for any provider the
  marker list misses. One typo signs as another agent whose key is local.

### B. Launch-bound agent identity (recommended)

The human, or whatever starts the agent, binds the identity once, at launch.
It sets `OUTBUILD_ACTOR=<agent-id>` and `OUTBUILD_PROJECT_ID=<project-id>` in
the environment of the agent process, for example
`OUTBUILD_ACTOR=claude-builder claude`.

`ob agent env <agent-id>` prints the exact lines to set. A provider's own
config can also carry them, such as Claude Code's `env` setting, Codex's
shell environment policy, or an OpenCode wrapper script.

Every shell command the agent runs inherits the variables, for every
provider alike. Inside a bound process:

- The bound actor is the only actor it can resolve or sign as. `--actor`
  naming anyone else is refused (the existing "managed identity must match"
  rule in `configureSigner`), and so are `--profile` and `profile use`.
- Reads resolve to the bound actor too, so `message inbox` and `status` show
  the agent's own view (fixes L5's silent owner view).
- A bound process in another project, where the project ID differs, refuses
  every write.

Outside a bound process, the only ambient identity is the owner's primary
profile. An agent that was not launched bound must still pass `--actor`,
exactly as today (option A as the fallback). But it can no longer move the
default, because `profile use` accepts only human principals.

- **For:**
  - Works for any agent that runs shell commands, with no detector.
  - Set once, so nothing depends on per-call discipline.
  - Reuses an existing, tested signer rule.
  - Removes three resolution tiers.
- **Against:**
  - Needs one step at launch.
  - An unbound agent behaves as in option A.
  - Like every client-side rule, it is not a hard boundary against a
    deliberately misbehaving process (that is R6).

### C. Per-agent credential stores ("mini workspace")

Each agent gets its own profile store and credential directory, so its key
is not in the shared keychain. It is passed at launch, or read from a
per-agent file only that launch knows.

- **For:** Agent A cannot load agent B's key by accident, because it is
  simply not there.
- **Against:**
  - Same-user processes can still read each other's files and environment,
    so this is not a hard boundary either.
  - It adds a second credential store to keep in sync, back up and
    relocate. That is the kind of machinery R4 removed.
  - Its real value, keys that agents cannot read, belongs with R6's
    owner-key work and should be designed there.

### D. Keep session binding (RFC 0016), extended per provider

Keep tier 5 and add detectors for more providers.

- **Against:**
  - Needs a detector for every provider, and the trial showed the gaps.
  - The per-project session table is empty on this machine.
  - Session IDs change on every restart.
  - It is the approach this RFC replaces.

## Decision: option B

Adopt **B**, with A's explicit `--actor` as the only path for an unbound
agent, and these rules in every option:

1. **One primary profile.** The machine-wide active profile may point only
   at a HUMAN principal. `profile use` refuses an AGENT principal. Loading
   a config whose active profile names an agent clears it, with a warning.
2. **One selection method per context.** Bound process: `OUTBUILD_ACTOR` at
   launch. Unbound: `--actor`. Retire:
   - `--profile` (kept as a deprecated alias for one minor release)
   - host labels (`OUTBUILD_HOST_LABEL`)
   - the per-session profile tables (RFC 0016)
   - `OUTBUILD_AGENT_ID`, now spelled `OUTBUILD_ACTOR` plus
     `OUTBUILD_PROJECT_ID`
3. **No silent owner signature from an agent.** An unbound write that falls
   through to the owner is refused when any known agent marker is present
   (`CLAUDECODE`, `CLAUDE_CODE_SESSION_ID`, `CODEX_THREAD_ID`, `OPENCODE`,
   `OPENCODE_SESSION_ID`, `AI_AGENT`), or the process serves MCP. This is a safety net only; B does not depend on
   detection.
4. **Visible identity.** `profile current` and every human receipt show
   whether the identity is launch-bound, explicit, or the owner default.

Resolution becomes four tiers:

1. Bound `OUTBUILD_ACTOR` (exclusive).
2. `--actor`.
3. The owner's primary profile.
4. The project owner.

## Migration

- `config.json`:
  - drop `active_profile_by_session` and
    `active_profiles_by_session_project`
  - drop `host_label` from profiles
  - clear `active_profile` if it names an agent
- Profiles otherwise stay. They are the index from (project, actor) to a
  keychain credential, and nothing in the keychain moves.
- `OUTBUILD_AGENT_ID` keeps working for one minor release, read as
  `OUTBUILD_ACTOR`, with a deprecation warning.
- No event, schema, or authority change. Resolution and the signer check
  are client-side, and every signature is still verified by the authority.

## Tests (exit criterion 3)

- Two bound processes in one project, A and B: A cannot sign as B, as the
  owner, or as an unregistered ID, by `--actor`, `--profile`, or
  `profile use`. The same holds the other way.
- A bound process cannot change `active_profile`, and its reads resolve to
  itself.
- `profile use` with an agent profile is refused, and a config naming one is
  cleaned on load.
- An unbound process with an agent marker and no `--actor` is refused on
  write and never signs as the owner.
- A plain human terminal with no markers still defaults to the owner.
- A bound process pointed at a different project refuses writes.

## Not decided here

- Hard isolation of keys from agent processes (owner key first): R6.
- Grant-based registration and activation templates (R2 L3): R6.

## Implementation notes (2026-12-11)

- `identity.ResolveActor` has four tiers: launch binding, `--actor` (and
  the deprecated `--profile`), the primary profile, the project owner.
  Removed: `OUTBUILD_HOST_LABEL`, the per-session profile tables,
  `DetectProviderSessionID`, the RFC 0017 ambiguity flag and the RFC 0019
  TUI preference. A human-only primary profile makes them unnecessary.
- Profiles record `principal_type`. Init saves the owner as HUMAN and
  registration saves the new principal's type. Older profiles get their type
  from project state the first time an unbound command runs in the project.
- `LoadUserConfig` rewrites a pre-R5 config once: it drops the session
  tables and host labels, and clears a primary profile that names an agent,
  with a warning.
- `outbuild agent env --id <agent-id>` prints `export` lines for `eval`.
  With `--json` it returns them in the envelope. Binding a human is refused.
- Tests: `TestAgentIdentityIsolation` (two bound agents, wrong project,
  unregistered or human binding, self-registration while bound, deprecated
  variable, three marker kinds, human terminal, cleanup of an agent primary
  profile) and `TestAgentEnvPrintsTheLaunchBinding`, plus unit tests for
  resolution order, environment parsing, marker detection and config
  migration.

## Review changes (codex, 2026-12-11)

- `OUTBUILD_PROJECT_ID` is required with `OUTBUILD_ACTOR`; setting only one
  is an error, so a bound ID can't be carried into other projects.
- Every command that changes the local profile index (`profile use`,
  `profile relocate`, `profile remove-project`, the automatic stale-path
  repair and principal-type recording) refuses or skips in an agent process,
  before any side effect.
- Human receipts for signed writes show how the signer was chosen
  ("Identity: launch-bound (OUTBUILD_ACTOR)", "explicit --actor", and so on).
- Profile-index writes are serialized: `identity.UpdateUserConfig` holds an
  exclusive cross-process lock (`config.lock`) while it re-reads, changes and
  atomically replaces `config.json` through a temp file unique to each write.
  Every writer uses it, and `LoadUserConfig` no longer writes; a needed
  migration runs through the same locked path. A 24-process regression test
  covers concurrent migration and updates.
