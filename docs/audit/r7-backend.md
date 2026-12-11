# R7 backend implementation

R7 continues the audit work in [R1](r1-architecture-audit.md), [R2](r2-agent-lifecycle.md), and [R3](r3-workspace-usage.md). The starting point was the accepted R5 and R6 commit `a231894` and Claude's R7 reliability changes.

## Reliability and migration

| Finding | Implementation |
| --- | --- |
| D1, D9, D10 | Closed in R4 and R5. Identity updates use a lock and unique temporary files, and CLI tests isolate provider environment variables. |
| D2 | Personal, Team, and cache history pages have byte and count limits. Sync reduces the requested count on an oversized response. |
| D4 | Idle daemons shut down and release their endpoint. Build, project, and root matching still govern replacement. |
| D5 | A write signature is checked before consuming a principal's rate limit. A retry after a key change must match the stored authenticated signature. |
| D6 | Personal history lives in `.outbuild/data/authority.db`. Reconciliation backs up the project, checkpoints the SQLite WAL, and renames the database. |
| D8 | Snapshot-copy and marshaling errors reach callers before any projection is committed. |
| D11, D12 | Removed unused cache recovery code and normalized replayed event times to UTC. |
| D13 | A Team deletion can retry the exact authenticated request after a lost response. The tombstone stores a hash of that request. Arbitrary requests for a missing project still fail. |
| U12 | Initialization requires `--force` for the home directory or filesystem root. |

PostgreSQL migration 10 removes the derived invocation, delivery, runtime, policy, and environment tables. It preserves their signed history. If any retired table still holds rows, normal server startup waits for explicit migration approval. The migration also removes a status-only worktree constraint that would otherwise block claims after a lease has lapsed. The transition still checks live claims under the authority's project lock.

## Storage, documents, and workflow

- Personal schema 3 rebuilds the projection from verified history and stores an independent row per entity. The prior snapshot column stays empty after migration. Common task, message, and document mutations read the rows they use. Operations with cross-entity validation can still load additional project state. CLI task, document, message, and attention reads request their relevant collections. Both authority and cache reads preserve the synchronization metadata.
- Document section updates require a base version and record a signed patch. They preserve title, tags, and other sections. Legacy full-body updates and their event history remain readable.
- `task take` claims and starts a task in one event. `task release` reopens the task. After the recorded grace period, lapsed leases appear in attention and the claim can be taken again. A task-linked message from the current holder can extend its lease.
- A task sent to review names an active reviewer. The named reviewer or project owner can complete it. CLI and MCP attention share the same per-principal view. MCP exposes task take, release, review, and completion. `whoami` and positional show IDs provide shortcuts for common reads.

## Deferred items

| Finding | Remaining work |
| --- | --- |
| D3 | Team writes still load and compare full projections. An explicit dependency plan is needed for protocol checks that search other tasks or approvals. Personal uses that fallback for cross-entity operations. |
| D14 | Existing event history remains cursor-based. Collection-scoped task, inbox, and attention reads retain their current response contracts. Server-side cursor pagination and search across these collections require an explicit shared CLI, MCP, and desktop contract. |
| D7 | Section updates avoid logging full bodies for small edits. Blob deduplication still needs a sync and replay contract that keeps historical bodies available on offline caches without changing signed events. |
| L8 | A Team grant still assumes the agent already has the authority connection details. The existing bearer credential authorizes the Team authority rather than one enrollment. A scoped bootstrap credential needs its own authority contract before a grant can carry it. |

## Upgrade and rollback

Personal schema 3 and PostgreSQL schema 10 change what older binaries can open. The upgrade backup precedes Personal migration. Restore that backup to the legacy database location before running a pre-R7 binary, and keep the newer database separately if any writes happened after the upgrade. For Team rollback, restore a schema-compatible database backup before starting the older server. Neither procedure should be pointed at a live workspace while its daemon or server is running.

Phase 6 remains parked. R8 is a separate phase.
