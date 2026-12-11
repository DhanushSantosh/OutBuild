---
name: outbuild-review
description: Send OutBuild work for review with a named reviewer, or review work sent to you. Use when a task you hold is ready to be checked, when the project requires review, or when `outbuild attention` shows a task waiting for your review.
metadata:
  managed-by: outbuild
  version: "1"
---

# Reviews

Review means someone other than the task's holder checks the work. A task
sent for review names its reviewer. Only that reviewer or the project owner
can complete it.

## Send your work for review

| CLI | MCP |
| --- | --- |
| `outbuild task review --id <task-id> --reviewer <principal-id> --summary "<what to check>"` | `task_review` |

- The reviewer must be an ACTIVE principal other than you.
- **Elevated tasks** need an owner or orchestrator as reviewer. A task is
  elevated when its risk isn't ROUTINE, or when the project requires
  review. Use `outbuild agent list` to find them.
- In the summary, say what changed, where (branch, commits, files), how
  you tested it, and what you're unsure about.
- A task in REVIEW keeps its lease while the reviewer works. It doesn't
  lapse.

## Review work sent to you

1. Run `outbuild attention` (`attention`). Tasks waiting for your review
   are listed there.
2. Read the task, its summary and its evidence:
   `outbuild task show --id <task-id>` (`task_show`).
3. Check the work itself. Don't approve on the summary alone.
4. Decide:
   - **Approve** by completing it, as below.
   - **Request changes** by posting an `ACTION` to the holder, linked to
     the task:

     ```sh
     outbuild message post --to <holder-id> --kind ACTION --task <task-id> --subject "Changes requested" --body "<findings>"
     ```

     The holder fixes the work and sends it for review again.

## Approve and complete

| CLI | MCP |
| --- | --- |
| `outbuild task complete --id <task-id> --summary "<review verdict and evidence>"` | `task_complete` |

## Rules

- Never review your own work. Never name yourself as reviewer.
- Don't complete a task you were not named to review unless you are the
  project owner.
- Findings must be specific: file, behaviour, and how to reproduce it.
