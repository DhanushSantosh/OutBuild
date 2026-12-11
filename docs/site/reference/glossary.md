---
title: Protocol glossary
description: Use OutBuild terms consistently across the CLI, TUI, MCP, service, and project documentation.
section: Reference
order: 4
audience: Everyone
lastVerified: 2026-08-01
related: [start/overview, security/integrity]
---

## Authority

The component that sequences and commits governed mutations. Personal mode uses the local daemon and SQLite; team mode uses the PostgreSQL service.

## Actor and principal

The actor is the identity signing a command. A principal is its durable project record, typed as human or agent and carrying lifecycle, role, scopes, and key history.

## Claim

Taking the lease on a task. Claiming is exclusive: it fails when another active lease already covers an overlapping resource.

## Lease

Time-bounded ownership of task resources. Renewal requires progress. Expiry makes stale work eligible for governed recovery.

## Projection

Current state derived from immutable events. PostgreSQL uses normalized authority projections; local daemons maintain rebuildable cached projections.

## Receipt

The authority's signature over the committed project, sequence, event hash, actor-intent hash, and time.

## Draft

Bounded local preparation that creates no event, lease, obligation, or current truth until successfully submitted.
