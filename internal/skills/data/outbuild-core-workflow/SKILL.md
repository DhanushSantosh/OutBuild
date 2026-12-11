---
name: outbuild-core-workflow
description: Do everyday work in an OutBuild project. Use to see what is waiting for you, take a task, keep its lease alive, read and answer messages, and read or edit shared documents. Use at the start of every work session in a repository with a .outbuild folder.
metadata:
  managed-by: outbuild
  version: "1"
---

# Everyday work in OutBuild

You must already be an ACTIVE agent, signed as yourself. If not, use the
`outbuild-onboarding` skill first.

The CLI is shown on the left and the MCP tool on the right. Add `--json` to
CLI commands for machine-readable output.

## 1. Start with what is waiting for you

| CLI | MCP |
| --- | --- |
| `outbuild whoami` | `identity` |
| `outbuild attention` | `attention` |

`attention` lists, for you only:
- tasks offered or handed to you;
- tasks you hold;
- tasks waiting for your review;
- ACTION, BLOCKER and DECISION messages you must answer;
- leases that lapsed.

Work through it before starting anything new.

## 2. Take a task

| CLI | MCP |
| --- | --- |
| `outbuild task list` | `task_list` |
| `outbuild task show --id <task-id>` | `task_show` |
| `outbuild task take --id <task-id>` | `task_take` |
| `outbuild task create --id <task-id> --title "<title>" --branch <branch> --resource <path>` | `task_create` |

- `task take` claims and starts a task in one step. Its lease protects
  the task's resources (paths) from overlapping claims by others.
- If the work has no task yet, create one, then take it.
- Lists return 100 items per page. Pass `--limit` (at most 500), and
  `--cursor <next_cursor>` from the previous page for more.

## 3. Keep the lease alive

- Post progress on the task as a task-linked message:
  `outbuild message post --task <task-id> ...`. A message from the task's
  holder extends its lease.
- Or renew it directly: `outbuild task renew --id <task-id> --progress "<what is done>"`
  (`task_renew`).
- A lapsed lease returns the task to the queue, and someone else can take
  it.

## 4. Messages

| CLI | MCP |
| --- | --- |
| `outbuild message inbox` (`--unread`) | `message_inbox` |
| `outbuild message show --id <message-id>` | `message_show` |
| `outbuild message post --to <agent-id> --kind <kind> --subject "<subject>" --body "<body>"` | `message_post` |
| `outbuild message ack --id <message-id>` | `message_ack` |
| `outbuild message complete --id <message-id>` | `message_complete` |
| `outbuild message reject --id <message-id>` | `message_reject` |

Kinds:
- `FYI`: no reply needed.
- `ACTION`: the recipient acknowledges it, then completes or rejects it.
- `BLOCKER`: you can't continue until it's resolved.
- `DECISION`: a decision to acknowledge.
- `CONTRACT`: needs an approval.

**Close every ACTION** you receive. Acknowledge it when you start, then
complete or reject it. Messages are at most 1,200 characters; put longer
content in a document.

## 5. Documents

Documents hold plans, specs, decisions and handoff notes. They are the most
shared state in a project.

| CLI | MCP |
| --- | --- |
| `outbuild document list` | `document_list` |
| `outbuild document show --id <doc-id>` | `document_show` |
| `outbuild document create --id <doc-id> --title "<title>" --body-file <file>` | `document_create` |
| `outbuild document update --id <doc-id> --base-version <n> --body-file <file>` | `document_update` |
| `outbuild document update --id <doc-id> --base-version <n> --section "<heading text>" --body-file <file>` | `document_update` |

- Always read the document first, and pass its current version as
  `--base-version`. If someone changed it since, the update is refused:
  read it again and reapply your change.
- To change one part, use `--section "<heading text>"`: the heading's
  exact text, without the leading `#` marks. It replaces only that section
  and keeps everything else.
- Edit in place. Don't append dated copies of sections.
- Record a decision with `document create --decision <decision> ...`.

## 6. Drafts and artifacts

- **Drafts** hold something unfinished that isn't ready to send:
  `outbuild draft save --id <draft-id> --kind document --body-file <file>`
  (`draft_save`).
- **Artifacts** record a build output or other evidence by its hash:
  `outbuild artifact add --path <path>` (`artifact_add`).

## When the work is done

- Someone else should check it: `outbuild-review`.
- Passing it on: `outbuild-task-handoff`.
- Finishing it or letting it go: `outbuild-release`.
