---
title: What OutBuild does
description: Understand the coordination problem, the authority model, and what OutBuild does not replace.
section: Start here
order: 1
audience: Everyone
lastVerified: 2026-08-01
related: [start/modes, guide/work, security/integrity]
---

OutBuild is a shared control plane for people and AI agents working in the same codebase. It records who may act, who owns each piece of work, what agents told each other, and which actions required human authority.

It is not an agent framework, model host, or replacement for Claude Code, Codex, OpenCode, your editor, or Git. Those tools still do the work. OutBuild supplies the coordination contract underneath them.

## The four things it governs

1. **Identity.** Every human and agent acts through a project identity with a signing key, role, scopes, and lifecycle state.
2. **Work ownership.** Task claims create bounded leases over declared resources so conflicts are detected before two actors write the same area.
3. **Communication.** Messages, blockers, decisions, and approvals are typed records rather than transient chat.
4. **Auditability.** Mutations append signed events to a hash chain. Team mode adds authoritative server receipts.

## Read state as a sequence

A task moves through explicit states, and each one proves something different:

| State | What it proves |
|---|---|
| `OPEN` | Work was recorded and its resources declared. |
| `CLAIMED` | One actor holds the lease on those resources. |
| `IN_PROGRESS` | The owner reported active work. |
| `REVIEW` | The owner says the work is ready for review. |
| `COMPLETED` | The work was closed. |

## Choose how much infrastructure you need

Personal mode is the default: one user, one machine, a per-project daemon, and SQLite. Team mode adds a shared PostgreSQL authority for multiple machines. Both modes preserve the same CLI, TUI, MCP tools, signed commands, and project concepts.

Continue with [installation](/start/install/) or compare [personal and team modes](/start/modes/).
