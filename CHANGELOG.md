# Changelog

All notable user-facing changes are documented here. This project follows [Keep
a Changelog](https://keepachangelog.com/en/1.1.0/) and Semantic Versioning.

## [Unreleased]

### Added
- Five versioned agent skills for onboarding, core work, handoff, review, and
  releasing work. `init` and `agent join` install them in the project.
  `skill list`, `skill show`, and `skill install --check` expose the
  bundled version and detect outdated copies.
- MCP adds document listing, reading, creation, and version-checked updates,
  plus task handoff, message replies, drafts, and artifact tools.
- `task list`, `message inbox` and their MCP tools return one page at a time,
  100 items by default and up to 500, with `--cursor` and `next_cursor` for the
  next page. `attention --limit` caps each section and reports what it left
  out. MCP gains a `task_list` tool.
- In a Team project, `agent grant` prints a launch line that is enough to join
  from another machine. `agent join` sets up the checkout, and the agent never
  needs the shared authority token. That access covers only its project, and
  ends when the agent is suspended or revoked. Several agents can join one
  checkout without depending on each other's access.
- The Mac app takes the elevated-key passphrase itself. Approving, activating,
  revoking, renaming, suspending, provider changes, setting up or replacing the
  elevated key, and deleting a project no longer need Terminal.
- The Mac app invites agents and withdraws unused invitations, takes and
  releases tasks, shows and installs OutBuild's agent skills, installs CLI
  updates, and upgrades every project on the Mac from the app's Settings after
  listing what changes. It offers to set up the elevated key right after
  creating a project. Forms gain the claim duration, a decision switch for new
  documents, and an event range for verifying history.
- The Mac app no longer shows CLI commands or opens Terminal. The command
  browser, its ⌘⇧K shortcut, the TUI and MCP launchers and the shell completions
  are gone. Advice from the CLI names the matching control in the app instead.
- `update --check` reports whether a newer release exists. It never installs or
  upgrades anything, and never offers a release older than the installed one.
- `project upgrade --plan <digest>` applies only the plan that was reviewed, as
  returned by `project upgrade plan --json`. If the plan has changed since, it
  fails with `UPGRADE_PLAN_CHANGED` and changes nothing.
- `agent elevate-key --check` reports which elevated key is registered and
  whether it is usable on this machine. It signs nothing.
- Error codes `PASSPHRASE_REJECTED` and `ELEVATED_KEY_NOT_STORED`, and
  `prompt_protocols` in `version --json`.
- `profile owner set`, `show` and `clear` save one owner profile for this
  computer: an owner ID and a name. `init` uses it when `--owner` is not
  given, and records the name on the new project's owner. Existing projects
  keep their owner, and every project still has its own signing keys.
- The Mac app has a first-run setup that checks the command-line tool and
  saves the owner profile. It resumes where it stopped. Each project then has
  a Get Started guide that ticks its steps from what happened in the project
  and points at the control for the next one. Both are in the Help menu.
- Projects in the Mac app can have a photo, such as a logo. It is resized,
  stripped of metadata and kept on that Mac only.
- OutBuild Agent, a chat in the Mac app (⇧⌘A) that reads tasks, messages,
  documents, history and doctor results across your projects and explains
  them. It can also propose changes, alone or as a plan: new tasks, messages,
  document edits, doctor repairs, agent roles and more. A card shows exactly
  what would change, and nothing happens until you allow it. It signs its own
  work as `codex-outbuild`, never as you, and never sees your passphrase. It
  has its own place in the window, outside any project. It runs the Codex on your Mac with your own ChatGPT plan,
  and what it reads is sent to OpenAI. Each project has a switch for it in
  Project settings, and Team projects start off. Chats stay on your Mac.
- Documents, messages and task summaries in the Mac app show nested lists,
  checklists and quotes of several lines properly.

### Changed (tasks)
- `task review` names a reviewer. For a non-ROUTINE task, or when the project
  requires review, the reviewer must be an owner or orchestrator.
- A task waiting for review no longer lapses while its reviewer works.
- The desktop app and TUI ask who should review a task before sending it for
  review. The desktop inbox reads every page instead of the newest 500
  messages.

### Changed
- CLI `agent-instructions`, MCP `get_started`, and project onboarding
  teach the same grant, join, and task workflow as the skills.
- Whole-body document updates preserve omitted titles and tags.
- A small change to a large document is recorded as an edit instead of a full
  copy of the body. Builds before this one can't replay those events.
- Both authorities load only the records a write needs, so writes stay fast
  as a project grows.
- The Mac app has one Add Project command (⌘O) that opens a folder, or sets
  it up if it is new. ⌘⇧N is gone.
- The Mac app's sidebar lists eight pages instead of seventeen. The others
  are tabs of those pages, and stay in search. Repeated buttons, status
  lines, identity cards and the Shortcuts tab were removed.
- Take in the Mac app asks how long to hold the task, then claims and starts
  it. The separate Claim action is gone. Verifying history is done in Audit &
  health.

### Fixed
- The Mac app uses the same soft top-edge fade across vertically scrolling panes.
  Each pane fades as it scrolls, keeping fixed headers clear.
- A failed save while registering or replacing an elevated key could leave the
  project expecting a key nobody had. The new key is now saved before the request
  is sent, and an interrupted setup finishes with the next owner action.
- `project delete` stops if the project's folder, ID, mode or authority changes
  after it was confirmed.
- Team history and idempotent replies use UTC. History searches use the same
  UTC timestamps as the displayed results, including results from older caches.
- `outbuild profile use` accepts either a positional profile name or `--name`.
  Provider sessions keep a separate profile selection for each project.
  Keep CLI and daemon versions aligned during upgrades and rollbacks. Older
  binaries ignore project-scoped selections and can discard them if they
  rewrite the local config. Back up the config before rolling back and
  explicitly reselect the intended signing profile after changing versions.
- The Mac app's Details panel describes the item on screen. It showed a
  document while Drafts or Artifacts was open, and the first item in a list
  when nothing was selected.
- A folder that is not a project no longer stays in the Mac app's project
  list after it fails to open.

### Security
- Updated `golang.org/x/net` to v0.64.0 to address GO-2026-7052.
- Releases, CI and the server image build with Go 1.26.12, which includes
  security fixes in `net/http`, `net/textproto` and `crypto/tls`, among other
  standard-library packages. Verifier pins for the next release are generated
  with the new toolchain.

## [1.1.0] - 2026-10-07 — “Open Frequencies”

*Teams can register their own agent providers as signed project state. Agent
identities now describe the runtime they actually use without waiting for a
new CLI binary.*

**Added**
- Register, inspect, retire and reactivate project providers through the CLI,
  MCP and TUI. The owner or an active orchestrator can manage them.
- Register agents under a project provider such as `gemini`; interactive CLI
  and TUI registration can create a missing provider first.

**Security**
- Updated site dependencies to clear the high-severity npm audit advisories
  found during release validation.

### Added
- Project-registered agent providers (RFC 0050). Agent IDs are no longer
  limited to `claude`, `codex` and `opencode`: the owner or an active
  orchestrator, human or agent, can register a provider such as `gemini`
  for a project with the `provider add` command, after which `gemini` and
  `gemini-<suffix>` agents can register. Providers are signed project events,
  so personal and team authorities accept the same set. `provider retire`
  stops new registrations while existing agents keep working; the built-ins
  cannot be retired. Names are 2-24 lower-case letters and digits, with no
  hyphens, and cannot clash with an existing principal ID.
- the `provider` subcommands `add`, `list`, `show`, and `retire`, the MCP `provider_list`,
  `provider_register` and `provider_retire` tools, and a TUI Providers view
  (Team group, or Settings › Agent providers) with register, retire and
  reactivate actions.
- `agent register` run interactively with an unregistered provider offers to
  register it first, in the CLI and the TUI; the TUI register form gains a
  provider field and derives the agent ID from it. `agent show` displays
  the agent's provider.

### Changed
- Shared servers apply automatic, additive PostgreSQL migration 8, which
  creates the `providers` table. A v1.0 server refuses a database at
  schema 8.

### Security
- Updated site dependencies after new high-severity npm advisories were
  reported; both site audit gates pass.

### Compatibility and known limitations
- Existing `claude`, `codex` and `opencode` agent IDs continue to work, and
  registering a provider does not install an executable or configure a
  worker adapter. A local declarative adapter still controls execution.
- Upgrade a team authority before using custom providers. Migration 8 is
  automatic and additive, but a v1.0 server refuses the newer schema.
- Retiring a provider blocks new agent registrations; existing agents keep
  their identities and access until separately suspended or revoked.
- The trusted self-hosted-team scope and the v1.0.0 platform-signing and
  native OpenCode limitations remain unchanged.

## [1.0.0] - 2026-10-04 — “Pilot”

*The first stable release. Every provider turn now runs under processes and
permissions the worker owns: OpenCode edits are allowed only when the policy
says so, one session can no longer approve another's request, and cancelled
or closed providers are cleaned up. From here on, breaking changes to the
public contract require a new major version.*

**Breaking**
- **Breaking:** stop old Codex/Claude live workers and recycle their brokers
  before upgrading; live runtimes are now scoped per project, and new workers
  do not adopt legacy processes (`live attach --unscoped` reaches old ones).
- **Breaking:** `--codex-ignore-user-config` is rejected by Codex live and
  Codex ACP instead of being silently ignored; use the Codex exec adapter.
- **Breaking:** restart OpenCode live workers to get policy enforcement; each
  now owns its native server, so attach with the `opencode attach` command
  the worker reports.

**Security**
- OpenCode live enforces the permission mode on every turn and preserves
  native deny rules; only `acceptEdits` allows edits.
- OpenCode permission prompts are answered only for the session that owns them.
- Orchestrator-grant approvals honor their expiry.

**Fixed**
- Cancelled or closed providers are terminated, including their child
  processes, instead of overrunning their deadline.
- Malformed agent follow-up actions are rejected instead of half-executed.
- Expired deliveries wait out their retry backoff.
- The TUI stays within the terminal on tiny resizes.
- Replacing an incompatible daemon no longer fails with `SQLITE_BUSY`.

### Security
- OpenCode live policy enforcement (RFC 0049). Each OpenCode live worker owns
  a native server on an assigned loopback port for as long as it runs and
  stops it on shutdown or one-shot exit; existing shared native servers are
  untouched. Before every turn the worker resets only its own instance,
  installs restrictive rules that preserve native denies, and reads them back
  before prompting. Reads use the existing read policy, edits are allowed only
  in `acceptEdits`, and governed operations stay denied. Earlier "always"
  approvals, from a previous turn or another runtime, do not carry over.
  Original and managed rules are recorded durably, guarded by an OS lock, and
  recovered after a crash or a lost response. Failed preparation or an unknown
  external rule change stops the turn safely.
- OpenCode live permission routing (RFC 0048). Permission watchers answer only
  their own provider session; foreign, missing or malformed session IDs get no
  reply, governance record or denial tracking. Event subscriptions send the
  same project directory header as REST calls.
- Optional orchestrator-grant approval expiry is enforced on activation and
  role switching (RFC 0046). An expired conventional grant can be re-requested
  but needs a fresh human approval; historical replay and approvals without an
  expiry are unchanged.
- Codex live explicitly applies the requested sandbox on new and resumed
  threads and fails closed when the requested isolation is unsupported.
- Corrupt encrypted credential nonces are rejected without crashing
  decryption.

### Changed
- Managed Codex and Claude live runtimes use project-scoped broker keys
  (RFC 0045), so independent projects can reuse runtime IDs without
  collisions. `live attach` resolves the local project or accepts
  `--project-id`; `--unscoped` explicitly selects legacy or manual
  registrations. Stop old workers and recycle their owned brokers before
  upgrading; new scoped workers do not adopt legacy processes.
- Codex live and Codex ACP reject `--codex-ignore-user-config` before launch
  (RFC 0042, RFC 0044), because neither can honor it; choose the native Codex
  exec adapter for isolation.
- Codex live runtimes propagate additional writable directories on new and
  resumed threads and reject invalid directory paths before launch.
- The landing release page presents stable releases only; beta release notes
  are preserved in the docs archive.
- Both sites present one selected release at a time. The docs keep beta
  history in a collapsed archive with a release dropdown, preserving direct
  links and the complete Markdown history.

### Fixed
- Exec-provider cancellation terminates invocation-owned process groups
  (Unix) and jobs (Windows) and bounds output draining, instead of waiting
  indefinitely on pipes inherited by child processes (RFC 0047).
- ACP sessions reap their spawned provider process on close, including failed
  handshakes, and safely share cleanup across repeated or concurrent calls.
- Failed Codex live startup terminates its subprocess instead of leaving an
  unregistered provider running after a handshake failure or timeout.
- Codex live detects a crash after turn acknowledgement and resumes or retries
  promptly, preserving observers and any final answer received before exit.
- Codex live returns terminal provider errors instead of waiting for the
  deadline.
- Structured agent follow-up actions with trailing JSON values or garbage are
  rejected instead of executing the first value and ignoring the rest.
- Expired delivery reservations honor their newly recorded retry backoff
  rather than immediately launching another attempt from an outdated cache
  snapshot.
- Custom adapter prompts identify the actual invocation requester separately
  from the executing agent.
- The final TUI frame, including overlays, is bounded to the actual terminal
  size, and navigation state survives tiny or zero-area resizes.
- The draft store sets its busy timeout before its first database operation,
  so a replacement daemon no longer fails to start with `SQLITE_BUSY` while
  the old one is still exiting.

### Maintenance
- Apply a temporary, integrity-pinned cache-policy security patch during site
  dependency installation (RFC 0043); retain upstream provenance and tests
  until a behaviorally verified upstream release replaces it.
- Update Go crypto and module dependencies to versions containing upstream
  SSH denial-of-service and checksum-log verification fixes.
- The coverage gate fails when a declared package measurement is missing,
  instead of passing on absent output.
- Documentation and test examples use synthetic identities and paths.
  Maintainer attribution policy is configured privately rather than embedded
  in source.

### Compatibility
- Stable SemVer applies from this release: breaking changes to the CLI, JSON
  envelopes, MCP tools, signed event formats and on-disk schemas require a new
  major version. The current stable minor is supported, and the previous
  stable minor receives critical security fixes for six months after it is
  replaced.
- Existing projects that require a schema migration run `project upgrade`
  once.
- OpenCode live is verified against OpenCode 1.18.33.

### Known limitations
- The release targets trusted self-hosted teams, not mutually untrusted
  tenants. Operator-managed authority tokens and local host and provider trust
  remain part of the deployment model; stronger tenant quotas and separation
  are deferred.
- OpenCode live: use the normal full `opencode attach` TUI; the `--mini`
  client stops watching after the per-turn reset. Leave `--session-id` unset,
  because native `ses_*` IDs fail the public UUID validation; automatic owned
  session continuity works. Turn preparation adds about ten seconds per turn
  while the native event stream becomes ready. A session with pending native
  Undo/revert state is refused until it is resolved in the native client.
- Windows Authenticode signing and Apple notarization are deferred; verified
  downloads can still show OS warnings.
- Real-provider tests ran on Linux; green Windows and macOS CI does not mean
  real providers were exercised there.
- Lists remain unpaginated full-state reads, interactive PTY delivery still
  uses echo heuristics, custom provider identities remain limited to the
  built-in set, and hosted project joining and first-class worker supervision
  remain deferred.

[Unreleased]: https://github.com/DhanushSantosh/OutBuild/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/DhanushSantosh/OutBuild/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/DhanushSantosh/OutBuild/releases/tag/v1.0.0
