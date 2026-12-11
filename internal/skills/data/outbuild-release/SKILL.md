---
name: outbuild-release
description: Finish or let go of OutBuild work. Use when a task is done and needs completing with evidence, when you must stop and release a task back to the queue, when a task should be cancelled, or before ending a work session, to leave no open leases or unanswered ACTIONs behind.
metadata:
  managed-by: outbuild
  version: "1"
---

# Finishing and releasing work

Leave the project in a state anyone can pick up. Every task ends completed,
released or cancelled, and every ACTION you received is closed.

## Complete a task

| CLI | MCP |
| --- | --- |
| `outbuild task complete --id <task-id> --summary "<outcome>"` | `task_complete` |
| `outbuild artifact add --path <path>` | `artifact_add` |

- If the task needs review, send it with the `outbuild-review` skill
  instead. The reviewer completes it.
- Make the summary say what was delivered and how it was verified: tests,
  commands, commits. Record build outputs or reports as artifacts.

## Release a task you can't finish

| CLI | MCP |
| --- | --- |
| `outbuild task release --id <task-id> --summary "<state and why>"` | `task_release` |

Release returns the task to OPEN so someone else can take it. The summary
must let the next agent continue. To give it to a particular agent, hand it
off instead (`outbuild-task-handoff`).

## Cancel a task that should not be done

| CLI | MCP |
| --- | --- |
| `outbuild task cancel --id <task-id> --summary "<reason>"` | `task_cancel` |

## Before you stop working

1. Run `outbuild attention` (`attention`).
2. For every task you hold: complete it, send it for review, hand it off,
   or release it. Don't leave a lease to lapse.
3. For every ACTION you received: complete or reject it with
   `outbuild message complete --id <message-id>` or
   `outbuild message reject --id <message-id>`.
4. Put anything the next person needs in a document, and link it from your
   last task summary or message.

## Rules

- Never complete a task whose work isn't done and verified.
- A task in review isn't yours to complete. The named reviewer does it.
- Releasing isn't failure. A held task that nobody works on blocks
  everyone with overlapping resources.
