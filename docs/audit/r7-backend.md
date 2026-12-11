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
| L8 | One stored access entry per checkout let one agent's suspension, or a failed second join, cut off every agent there. | Access is stored per agent. The client re-reads it when refused, and a failed join removes only its own entry. |
| L8 | A stream opened with grant access kept running after suspension. | Streams re-check the grant at every heartbeat. |
| L8 | Every failed grant check read the database. | Failed checks are rate-limited per address, and successful checks don't count against the limit. Grant refusals now say why. |
| L8 | Project delete and `profile remove-project` left the stored access behind. | Both remove it. |

## Codex review of fca9945

Codex reviewed the committed branch and requested changes. All were fixed:

| Area | Finding | Fix |
| --- | --- | --- |
| D7 | An edit's prefix and suffix counts were added before the bounds check, so huge signed counts could overflow it and crash validation or replay. | Each count is checked against what is left of the body, so the check can't overflow. A test covers the overflowing cases. |
| L8 | Every agent's access shares one credential entry with no lock. Joins at the same time could drop an entry, and a failed join restored an old snapshot over a later successful join. | Changes to the entry take a cross-process lock. A failed join's rollback changes only its own agent, and only while the entry still holds that join's token. Tests cover 16 concurrent joins and stale rollbacks. The credential store can't list entries, so per-agent records would still need a shared index. |
| Review | Desktop and TUI "Submit for Review" never named a reviewer, which `task review` now requires. | Both ask for a reviewer. The desktop picker lists active principals other than the holder, owners and orchestrators first. Tests cover both paths. |
| D14 | The desktop app read one inbox page of 500, and treated it as the whole inbox. | It follows `next_cursor` to the end. If a page fails, it falls back to the full message list rather than hiding older messages. |

Codex's re-review of 3fb71a4 found two more gaps in join rollback, both fixed:

| Area | Finding | Fix |
| --- | --- | --- |
| L8 | Access was stored before the project opened, but only a failure of the join step itself rolled it back. A failure in between, such as a conflicting launch identity, left the new access in place. | The rollback runs whenever the command fails, and is cleared once the join is recorded. The end-to-end test fails a join on its launch identity and checks the access is unchanged. |
| L8 | Two attempts with the same grant token looked identical, so a failed first attempt could remove a successful retry. | Each attempt stores a random attempt ID, and rollback matches it. |
| L8 | (Re-review of 963a8f0.) When the authority recorded the join but this machine's profile couldn't be saved, the rollback still removed the access, though the authority admits the agent. | Profile failures after a confirmed join, including the already-enrolled recovery path, are reported as `JoinProfileError`. The join command keeps the access and still reports the error. |

### Scope decisions (owner delegated)

**D7: stored as edits, not by hash.** The agreed item said large bodies would be stored once by hash. Storing a body by hash removes a byte only when an identical body is stored again. Successive document versions almost always differ, so hashing alone saves little. Edits save in proportion to how little changed, which is what real updates look like: 187 of 249 real updates would have been edits, and logged body bytes fell by 60–74%. Edits also keep each signed event complete. Hash storage would need a separate blob store that sync, replay, export, backups and retention all fetch from. That's a second source of truth the signed log must stay consistent with. A full rewrite costs its full size under either design. Edits are the design kept. Hash storage stays an option if identical large bodies ever become common, and the result hash each edit records already allows it.

**D14: responses bounded now, storage-level paging deferred.** The daemon still loads the selected collection before cutting out a page. Measured on the Team cache, one inbox page costs 5.8 ms with 1,000 messages, 35 ms with 10,000 and 190 ms with 50,000. The cost grows linearly, and responses stay at most 500 items. Paging in storage would need the Team cache stored as indexed rows per entity instead of one state document, plus SQL for each view. That's a cache schema migration, and it changes how the cache is synchronized. That cost isn't justified at current project sizes. It's recorded as follow-up work, to be done when a project passes about 10,000 items in one collection, or when view latency passes 50 ms.

## Upgrade and rollback

Personal schema 3 and PostgreSQL schema 10 change what older binaries can open. The upgrade backup precedes Personal migration. Restore that backup to the legacy database location before running a pre-R7 binary, and keep the newer database separately if any writes happened after the upgrade. For Team rollback, restore a schema-compatible database backup before starting the older server. Neither procedure should be pointed at a live workspace while its daemon or server is running. Pre-R7 binaries can't replay `document.patch`, `document.edit` or task review events, so a project that recorded any of them can only be rolled back to a backup taken before those events.

Phase 6 remains parked. R8 is a separate phase.
