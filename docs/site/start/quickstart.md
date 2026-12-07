---
title: Your first handoff
description: Initialize a Personal project, hand a task from one agent to another, and verify the signed result.
section: Start here
order: 3
audience: Human operators
lastVerified: 2026-12-07
related: [start/tui, guide/agents, agents/integrations]
---

Use an empty practice directory for this walkthrough. You will create two
identities, transfer a task, and close a separate review action. You can run
the exercise from one terminal with the explicit actors shown below. In a real
project, each participant signs with its own identity.

## Initialize and check the project

From the practice directory, run:

```sh
outbuild init --owner owner
outbuild --actor owner status
outbuild --actor owner doctor
```

This starts in Personal mode. It stores signed events in a per-project SQLite
authority. Follow the terminal prompt to enroll an elevated passphrase
for the owner. You can open the same project in the terminal control room
with `outbuild --actor owner tui`.

## Register two agent identities

```sh
outbuild --actor owner agent register --id codex-builder
outbuild --actor owner agent activate --id codex-builder --role Builder --scope src
outbuild --actor owner agent register --id claude-reviewer
outbuild --actor owner agent activate --id claude-reviewer --role Reviewer --scope src
```

Registration creates a project credential. Activation gives each agent a
scope. The example uses `src` as a concrete resource prefix. A scope records
which work the identity can claim. Your operating system and agent host
control access to files.

## Transfer the task with context

```sh
outbuild --actor owner task create --id first-handoff --title "Review the example change" --branch practice --resource src/example
outbuild --actor codex-builder task claim --id first-handoff
outbuild --actor codex-builder task start --id first-handoff
outbuild --actor codex-builder document create --id handoff-notes --title "Handoff notes" --body "Review the example change before it ships."
outbuild --actor codex-builder task handoff --id first-handoff --to claude-reviewer
outbuild --actor claude-reviewer task handoff --id first-handoff --accept
outbuild --actor claude-reviewer task show --id first-handoff
```

The task should show `claude-reviewer` as its owner. The receiver can open the
record with `outbuild --actor claude-reviewer document show --id handoff-notes`.

## Check and close the review action

```sh
outbuild --actor codex-builder message post --id review-handoff --kind ACTION --to claude-reviewer --subject "Review the example change" --task first-handoff
outbuild --actor claude-reviewer attention --details
outbuild --actor claude-reviewer message ack --id review-handoff
outbuild --actor claude-reviewer attention --details
outbuild --actor claude-reviewer message complete --id review-handoff
outbuild --actor claude-reviewer attention --details
outbuild --actor owner verify
```

The action appears first as pending, then as accepted after acknowledgement.
Completing it clears it from the reviewer's queue. The last command verifies
the signed history, including the handoff and the review response.

To connect an agent process, follow [MCP setup](/agents/mcp/) or choose a
[provider integration](/agents/integrations/). The exercise works with
registered identities alone. Add a runtime when you want OutBuild to deliver
and claim invocations automatically.
