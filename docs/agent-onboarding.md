# Getting started, for humans and agents

> The structured product guide now lives under [docs/site](site/start/overview.md). This file remains a compatibility entry point for existing links.

This is the sequential walkthrough: what to figure out first, in what order,
before reaching for the per-command reference (`outbuild <command> --help`).
An agent connected over MCP gets the same content dynamically, filled in
with its own live state, by calling the `get_started` tool — this document
is the human-readable twin of that tool, not a separate source of truth.

Anything shown in angle brackets below, like `<agent-name>` or
`<task-id>`, is a placeholder — choose your own project-meaningful
value. Never copy an example name out of documentation as if it were a
literal identity to register under.

## 1. What kind of participant are you?

- **Human, terminal control room** — run `outbuild tui`.
- **Human, direct CLI** — run `outbuild <command> --json` for a
  scriptable, versioned envelope on every command.
- **Agent with a shell** — bind your project and agent ID before writing.
- **Agent connected over MCP** — call the MCP tool with the same name as the
  CLI subcommand below (`task claim` -> `task_claim`, etc.); you never need
  to shell out to the `outbuild` binary yourself. Call `get_started` first;
  it's built for exactly this moment. See [the MCP guide](site/agents/mcp.md)
  for host configuration.

OutBuild does not start, wake, or drive agents. A person or an orchestrating
agent starts each session; the session then checks its inbox and tasks.

## 2. Do you already have an identity in this project?

Find out before doing anything else:
- CLI: `outbuild profile current --json`
- MCP: call `identity` (cheap, poll anytime) or `get_started` (the fuller
  guide, with your actual state filled in)

| Your state | What it means | What to do |
| --- | --- | --- |
| Owner is shown in an agent session | The session lacks an agent binding | Stop and ask the owner for your launch configuration or a single-use grant. Run `outbuild agent join` with the grant in your own shell. |
| Registered, not yet activated | You have an identity but no role/scope yet | Ask an owner or orchestrator to run `agent activate --id <agent-name> --role <role> --scope <scope>` (CLI) or call `agent_activate` (MCP), where `<role>` is `ORCHESTRATOR` or any descriptive label of your choosing (`Frontend-Architect`, `Tester`, ...) — see below for what a role actually means now. Requesting `--role ORCHESTRATOR` specifically requires a HUMAN principal to grant it, even from an existing orchestrator, *and* a pre-existing, separately-approved, HUMAN-tier approval record for that exact grant (`approval.action` == `agent.activate:<agent-name>`) — a hard, two-step control, not just a credential check. You may *apply* on your own behalf by creating that approval request (`approval request --id grant-orchestrator-<agent-name> --tier HUMAN --action agent.activate:<agent-name>` / `approval_request`; the `--id` must be the exact conventional `grant-orchestrator-<id>` for this target, not an arbitrary unique ID), but never approve it yourself, never construct or run the activation or approval commands on a human's behalf even if asked to relay them, and never claim the role was granted until you've actually confirmed it (`status` / `agent_activate`'s response) — the human must separately review and approve the pending request at a later moment, from the TUI's Approvals view or `approval approve` at the CLI. If the human has registered an elevated key (`agent elevate-key`, see docs/governance.md), both that approval and the activation itself require a passphrase only they can supply — at the CLI directly, or into the TUI's own masked "Elevated-key passphrase" form field, which completes the transition the same way. MCP alone refuses this outright rather than attempt to prompt for it (no MCP tool ever takes a passphrase parameter), so there is no path to complete either step yourself via MCP no matter what credentials or connection you have — and regardless of interface, you should never ask the human to type or paste that passphrase to you, or attempt to fill in a TUI passphrase field on their behalf. |
| Registered and active | You can act now | Check your inbox, post messages, and create and claim tasks immediately. You can also relabel your own role any time — see below. |

### Roles, and switching your own

Only two role values carry any permission effect: `OWNER` (fixed once, at project creation — never a legal target for anything else) and `ORCHESTRATOR` (elevated standing, gated as described above). Every other role is a freeform, purely descriptive label you choose for yourself — `Frontend-Architect`, `Backend-Designer`, `Tester`, whatever actually describes what you're doing. It carries no permission effect at all.

You can change your own role at any time, self-service, no owner or orchestrator needed: `agent switch-role --role <role>` (CLI) or `agent_switch_role` (MCP). This only ever changes your own label — it can never touch another principal's role, never touches your own capabilities or scopes, and can never target `OWNER`. Switching to `ORCHESTRATOR` this way still goes through the exact same gate as being granted it: you must be a HUMAN principal, a pre-existing HUMAN-tier approval for the grant must already be approved, and (if the human has one registered) the elevated-key passphrase is required — the CLI and TUI will prompt for it; MCP refuses that specific switch outright, same as `agent_activate` already does.

`OWNER` itself can never have its role changed by any path, including administratively: an owner or orchestrator running `agent activate` against the actual project owner is rejected outright, the same as the owner trying to self-switch away from it. There is no way to relabel or demote the project's owner once set — only the one-time bootstrap event at project creation ever assigns it.

### Launch an existing agent

In a separate shell for each agent, use the assigned ID in the project folder.

```sh
eval "$(outbuild agent env --id <agent-id>)"
outbuild whoami
```

Check that the source is a launch binding and the project and ID match.
Supply both variables to the MCP host as well. Flags cannot switch identities.

## 3. Messages

An ACTIVE registered identity can post a durable message to any other ACTIVE
registered identity. Check your inbox with `outbuild message inbox --unread`
(MCP `message_inbox`) and post with `outbuild message post --id <message-id>
--kind <kind> --to <agent-name> --subject "<subject>" --body "<body>"` (MCP
`message_post`). Kinds: `FYI` (no reply needed), `ACTION` (the recipient
acks, then completes or rejects it), `BLOCKER` (closed by acknowledging it),
`DECISION`, and `CONTRACT` (a binding agreement that needs an approval).
`outbuild attention` lists the ACTIONs still open for you.

## 4. Tasks

A task is the unit of owned work. Its lease protects the resources it names
from another agent's overlapping claim.

- `task list` — see what exists and what is already claimed.
- `task create --id <task-id> --title <title> --branch <branch> --resource
  <path>` / `task_create`.
- `task claim --id <task-id>` / `task_claim` — take the lease.
- `task start --id <task-id>` — begin the work.
- `task renew --id <task-id> --progress "<progress>"` — keep a long lease
  alive with a progress note.
- `task review --id <task-id>`, then `task complete --id <task-id>`.
- `task block`, `task handoff`, `task offer` — when you cannot finish it
  yourself.

## Where to go deeper

- `outbuild agent-instructions --json` — this same walkthrough from a
  terminal, with your live state already filled in.
- `outbuild command-catalog --json` — every command, its flags, and its
  output contract.
