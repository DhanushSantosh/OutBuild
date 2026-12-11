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

## Finished after the handoff

| Finding | Implementation |
| --- | --- |
| D3 | Both authorities load only the rows a write reads. `protocol.MutationScope` lists them for each bounded event type. Types whose checks search other tasks or approvals (claim, take, takeover, approvals and governance) still load the whole project. A shared scenario runs every bounded type, including rejections, on SQLite and PostgreSQL. Each step must match validation against the full state, and the stored state must match a replay of the log. With 1,500 documents of 8 KB each, a PostgreSQL write's state load fell from 20.6 ms to 0.09 ms. |
| D14 | `task list`, `message inbox` and `attention` read one daemon-computed view. Task and inbox pages are keyset-ordered by sequence, with an opaque cursor that stays stable while new items arrive. Pages hold 100 items by default and at most 500. Attention reports how many items each capped section left out. The CLI (`--limit`, `--cursor`, `next_cursor` in JSON) and MCP (`task_list`, `message_inbox`, `_meta.next_cursor`) return identical pages, and a contract test checks this. |
| D7 | A small change to a large document is signed as `document.edit`. The event keeps the unchanged leading and trailing lines of the current body, and records the inserted text and a SHA-256 of the result. A replay that would produce a different body fails. Bodies under 2 KB, rewrites, and supersessions stay full `document.update` events, and signed history is unchanged. On copies of two real projects, 187 of 249 updates would have been edits, and the body bytes logged fell by 60–74%. |
| L8 | In a Team project, `agent grant` prints a launch line that includes the authority's address and public key. `agent join` sets up a checkout that has no `.outbuild` folder yet and stores the grant's access for the project daemon. The authority admits that token only for its own project's reads and signed commands. It admits it while the grant is unused and unexpired, and after the join while the agent stays ACTIVE. Creating or deleting projects and reading metrics still need the shared token. No new table or migration is needed: the grant's stored hash is the credential. |

## Review findings fixed before commit

Claude reviewed the whole R7 branch before committing it and fixed these:

| Area | Finding | Fix |
| --- | --- | --- |
| Task review | A named reviewer could complete an elevated task (non-ROUTINE risk, or review required) without the owner or orchestrator role. | Elevated tasks can only name an owner or orchestrator as reviewer, and completion still checks the role. Earlier reviews that named a member stay with the owner. |
| Leases | A task waiting in REVIEW lapsed after its lease. It left the reviewer's queue and became claimable, discarding the review. | Tasks in REVIEW don't lapse. The rule is used only for validation and views, so replay is unaffected. |
| Daemon | The standalone `outbuild-daemon` (project `*`) checked a project folder it doesn't have, and stopped itself within 30 seconds. | It skips that check and has no idle exit. |
| D7 | A body with invalid UTF-8 can't round-trip through a signed JSON edit. Team servers older than this branch don't know `document.edit`. | Such bodies stay full updates. An older server's unknown-type refusal is retried once as a full update. |
| L8 | One stored access entry per checkout let one agent's suspension, or a failed second join, cut off every agent there. | Access is stored per agent. The client re-reads it when refused, and a failed join restores the earlier entries. |
| L8 | A stream opened with grant access kept running after suspension. | Streams re-check the grant at every heartbeat. |
| L8 | Every failed grant check read the database. | Failed checks are rate-limited per address, and successful checks don't count against the limit. Grant refusals now say why. |
| L8 | Project delete and `profile remove-project` left the stored access behind. | Both remove it. |

## Upgrade and rollback

Personal schema 3 and PostgreSQL schema 10 change what older binaries can open. The upgrade backup precedes Personal migration. Restore that backup to the legacy database location before running a pre-R7 binary, and keep the newer database separately if any writes happened after the upgrade. For Team rollback, restore a schema-compatible database backup before starting the older server. Neither procedure should be pointed at a live workspace while its daemon or server is running. Pre-R7 binaries can't replay `document.patch`, `document.edit` or task review events, so a project that recorded any of them can only be rolled back to a backup taken before those events.

Phase 6 remains parked. R8 is a separate phase.
