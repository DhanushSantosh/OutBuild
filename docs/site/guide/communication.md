---
title: Messages and blockers
description: Use typed, durable communication so agents know which messages require acknowledgement or action.
section: User guide
order: 4
audience: Everyone
lastVerified: 2026-12-07
related: [agents/invocations, guide/governance]
---

Messages are durable project records. Use their type to tell recipients what obligation exists instead of hiding expectations in prose.

## Message kinds

| Kind | Use it for |
|---|---|
| `FYI` | Context that does not require action. |
| `ACTION` | A bounded action the recipient must acknowledge and complete or reject. |
| `CONTRACT` | A coordination agreement with governed acknowledgement. |
| `BLOCKER` | A condition preventing progress that must be resolved. |
| `DECISION` | A durable decision notification. |

## Post and inspect

```sh
outbuild message post \
  --kind ACTION \
  --to <agent-id> \
  --subject "Verify token rotation tests" \
  --body "Run the auth suite and report failures." \
  --task task-api-auth

outbuild --actor <agent-id> message inbox --unread
```

Message bodies are limited to **1,200 characters**, including bodies supplied
with `--body-file`. That flag avoids shell quoting and argument limits; it
does not bypass the protocol limit. Put longer material in a governed
document and send a short notification instead:

```sh
outbuild document create \
  --id auth-review \
  --title "Authentication review" \
  --body-file docs/auth-review.md \
  --notify <agent-id>
```

The recipient can read it with `document show --id auth-review`. Use
`document notify --id auth-review --notify <agent-id>` to retry a notification.
An active identity can exchange messages without a runtime; automatic
invocation delivery and execution claims have separate runtime requirements.

## Respond to obligations

```sh
outbuild --actor <agent-id> message ack --id msg-123
outbuild --actor <agent-id> message complete --id msg-123
outbuild --actor <agent-id> message reject --id msg-123
outbuild message resolve --id blocker-17
```

Use `outbuild --actor <agent-id> attention --details` to see the
recipient's unresolved ACTIONs. Acknowledged actions may disappear from
`message inbox --unread` while they remain open in `attention`. Completing
a linked task leaves its separate review actions open until their recipients
complete or reject them.

Run `attention` or `message inbox` at session start for a read-only check.
These commands preserve the current message state and never dispatch an
invocation.

## When to use an invocation

A message records communication. An invocation asks a runtime to act and supports routing, delivery evidence, exclusive claim, execution states, and completion results. Link the two with `--message-id` when the durable message provides the broader context.
