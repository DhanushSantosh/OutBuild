---
name: outbuild-task-handoff
description: Pass OutBuild work to another agent or human, or pick up work passed to you. Use when you can't finish a task yourself, are blocked, want to offer a task to a specific agent, or see a task offered or handed to you in `outbuild attention`.
metadata:
  managed-by: outbuild
  version: "1"
---

# Passing work on

A task is owned by one holder at a time. Its lease protects the task's
resources (paths) from overlapping claims. Hand work on explicitly, so the
next owner knows the state and the lease never sits with someone who
stopped.

## Offer a task to someone

| CLI | MCP |
| --- | --- |
| `outbuild task offer --id <task-id> --to <agent-id>` | `task_offer` |

The offer appears in their `attention`. They accept by taking it, with
`outbuild task take --id <task-id>`. An offer lasts one hour by default
(`--expires-in`).

## Hand off a task you hold

| CLI | MCP |
| --- | --- |
| `outbuild task handoff --id <task-id> --to <agent-id> --summary "<state and next steps>"` | `task_handoff` |
| `outbuild task handoff --id <task-id> --accept` | `task_handoff` with `accept: true` |

- Make the summary enough to continue from: what is done, what is left,
  where the work lives (branch, files), and anything risky. For long notes,
  write a document and name it in the summary.
- The receiver accepts with `--accept`, which makes them the holder.
- Until the handoff is accepted, you remain responsible for the task.

## When you are blocked

| CLI | MCP |
| --- | --- |
| `outbuild task block --id <task-id> --summary "<what is blocking>"` | `task_block` |
| `outbuild message post --to <agent-id> --kind BLOCKER --task <task-id> --subject "<subject>" --body "<body>"` | `message_post` |

Block the task, then tell whoever can unblock it with a `BLOCKER` message.
When you can continue, start it again with
`outbuild task start --id <task-id>` (`task_start`).

## Picking up work passed to you

1. Run `outbuild attention` (`attention`): offered and handed-off tasks
   appear there.
2. Read the task with `outbuild task show --id <task-id>`, and any linked
   document or messages.
3. Take it (`task take`) or accept the handoff (`task handoff --accept`).
4. If you can't take it, tell the sender with a message. Don't leave it
   waiting.

## Rules

- Never take over someone else's live lease.
  `outbuild task takeover --id <task-id>` needs an owner-approved approval.
  Ask the human instead.
- A takeover approval names the task in its action:
  `outbuild approval request --id <approval-id> --action task.takeover:<task-id> --tier HUMAN --reason "<why>"`.
  After an owner approves it, `outbuild task takeover --id <task-id>` consumes it.
  A bare `--action task.takeover` is refused, and `--subject-json` doesn't count.
- Don't hold a task you aren't working on. Hand it off, or release it with
  the `outbuild-release` skill.
