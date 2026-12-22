---
title: Tasks and work leases
description: Declare write scope, claim work safely, renew with progress, and hand work between agents.
section: User guide
order: 3
audience: Everyone
lastVerified: 2026-08-01
related: [guide/communication, agents/integrations]
---

Tasks turn planned work into explicit ownership. A claim carries a lease and declared resources so overlap is rejected before conflicting work commits.

Run agent examples in the corresponding [bound agent session](/guide/agents/).
The `--actor` flag checks the current identity and cannot switch it.

## Create and offer work

```sh
outbuild task create \
  --id task-api-auth \
  --title "Add token rotation" \
  --repository local \
  --branch feat/token-rotation \
  --resource internal/auth \
  --resource tests/auth \
  --risk ROUTINE

outbuild task offer --id task-api-auth --to <agent-a> --expires-in 1h
```

Resources are coordination scopes, not filesystem permissions. Choose the narrowest stable paths or logical resources that describe where writes may happen.

## Claim and execute

```sh
outbuild --actor <agent-a> task claim --id task-api-auth --duration 4h
outbuild --actor <agent-a> task start --id task-api-auth
outbuild --actor <agent-a> task renew --id task-api-auth --progress "rotation path implemented; adding failure tests"
outbuild --actor <agent-a> task review --id task-api-auth --summary "ready for review"
outbuild --actor <agent-a> task complete --id task-api-auth --summary "token rotation and tests complete"
```

A heartbeat only proves process presence. Lease renewal requires a progress-bearing summary. This prevents a silent process from retaining work indefinitely.

## Block, hand off, or take over

```sh
outbuild --actor <agent-a> task block --id task-api-auth --summary "waiting for security decision"
outbuild --actor <agent-a> task handoff --id task-api-auth --to <agent-b> --summary "implementation complete; verify threat cases"
outbuild --actor <agent-b> task handoff --id task-api-auth --accept --summary "accepted verification"
```

Takeovers and shared-write exceptions are governed transitions. The authority rechecks role, lease, resource overlap, and required approval against the same locked state used to append the event. If the approval has an expiry, a new takeover or overlapping claim must occur before it expires; an already-granted lease is not revoked by expiry. Each takeover consumes exactly one eligible approval, so a later takeover needs a fresh authorization. A takeover approval names its task in the action, `outbuild approval request --action task.takeover:<task-id>`; the approval's subject JSON and digest are not consulted, and a bare `task.takeover` action is refused. Within a trusted self-hosted team, an orchestrator may approve its own takeover and any trusted active principal may redeem that approval.
