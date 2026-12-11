# R1 · Backend architecture audit

- **Phase:** R1 of `outbuild-backend-restructure`.
- **Task:** `restructure-r1-architecture-audit`.
- **Author:** claude.
- **Date:** 2026-12-11.
- **Baseline:** `dev` at `e7f5647`, installed `ob` 1.1.1-rc.1.dev.

This phase is documentation only. It changes no code. Every finding below carries a source pointer or an observation that can be reproduced. The owner accepted R1 on 2026-12-11 and settled the open decisions (section 7).

## 1. Summary

The core design is sound and should be kept:
- One rules engine (`protocol.ValidateTransition` plus `projection.ApplyEvent`) is shared by both modes.
- Commands are signed by their actor, and events form a hash chain.
- Idempotency keys are fixed before retries.

The problems sit around that core, in four layers:

1. **Storage does work proportional to the whole project on every operation, and in Personal mode it does it twice.** The full project state is a single JSON blob, 222 KB at 311 events. Every write re-serializes it once in the authority and again in a duplicate cache, and every read sends and parses all of it. Team mode does the equivalent: it loads every row, diffs every row, and holds a lock on the project while doing so.
2. **Process and file lifecycle is unmanaged.** Daemons never exit. The machine-wide profile file is updated without a lock. The authoritative history sits in a folder named `cache`.
3. **Most of the code and most of the fixes go to features that are barely used.** Provider-integration and live-delivery machinery is about 8,800 lines, 36 of the 131 CLI commands and 15 of the 34 MCP tools. It drew 40 fix commits since August, yet it has carried 1 invocation across two real projects.
4. **The surfaces agents use most are thin.** MCP has no document tools, no task start, complete or renew, no message acknowledge or complete, and no attention view, although those are the operations agents perform most often.

The target architecture (section 6) keeps the core, gives both modes one storage model that touches only the rows a command needs, makes the daemon a short-lived, version-checked helper, and removes the live and interactive layers.

## 2. Current architecture, as built

```mermaid
flowchart LR
  subgraph Clients
    CLI["cmd/outbuild → internal/app (6.7k)"]
    TUI["internal/tui (7.4k)"]
    MCP["internal/mcp (0.7k, 34 tools)"]
    DESK["apps/desktop (shells out to the CLI)"]
  end
  CLI & TUI & MCP --> SVC["internal/service<br/>sign command, retry, full State()"]
  SVC -- unix socket --> D["internal/daemon<br/>one per project, never exits"]
  subgraph Personal mode
    D --> PA["personalauthority<br/>SQLite: events + state_json blob"]
    D --> LC["localcache<br/>SQLite: events + second state_json blob"]
  end
  subgraph Team mode
    D --> LC2["localcache (SQLite cache)"]
    D -- HTTPS + bearer --> AU["authority (PostgreSQL)<br/>full loadState + diff per write"]
  end
  PA & AU --> RULES["protocol + projection<br/>(one shared rules engine)"]
  D --> DISP["daemon/connectors: invocation delivery<br/>webhook, local process, PTY"]
  DISP --> IS["interactiveserve (1.9k)"]
  W["internal/worker (2.9k, 9 adapters)"] --> CS["claudeserve / codexserve / opencodeclient / acpclient"]
```

### How a write travels (Personal mode)

1. `service.execute` resolves the signer and credential. If the command type requires it, it also unlocks the elevated key. It then signs a `controlplane.Command` with a fixed idempotency key (`internal/service/service.go:532-672`).
2. The daemon checks the command, then calls `personalauthority.Mutate` (`internal/daemon/daemon.go:185-254`).
3. `Mutate` runs one transaction (`internal/personalauthority/engine.go:143-280`). It:
   - reads `state_json`
   - checks the idempotency key and replays a stored result if it matches
   - unmarshals the whole state and verifies the signature
   - calls `ValidateTransition` and `ApplyEvent`
   - marshals the whole state again
   - inserts the event and rewrites `state_json`
4. The daemon then applies the same event to `localcache`. The cache parses, applies and rewrites its own copy of the full state (`internal/localcache/cache.go:132-197`).

### How a read travels

`service.State()` asks the daemon for `/state`. The daemon first syncs the cache from the authority, then returns the cache's full state (`internal/daemon/daemon.go:256-274`). There are about 70 such calls across `app`, `mcp`, `tui` and `worker`. There is no read endpoint for a single task, a message, or an inbox.

### How a write travels (Team mode)

`authority.Mutate` (`internal/authority/postgres.go:323`):
1. Takes `FOR UPDATE` on the project row.
2. Runs `loadState`, which reads every row of 12 entity tables plus project settings.
3. Copies the state with `cloneState`, a JSON round-trip that ignores errors (`internal/authority/postgres_projection.go:19-24`).
4. Validates and applies the command.
5. Runs `persistProjectionChanges`, which compares every entity with `reflect.DeepEqual` and upserts the ones that differ (`postgres_projection.go:197-261`).

## 3. Evidence

| Measure | Value |
| --- | --- |
| Non-test Go lines | ≈ 40,300 across 46 packages |
| Largest packages | `tui` 7,389 · `app` 6,749 · `worker` 2,917 · `authority` 2,110 · `interactiveserve` 1,850 · `protocol` 1,744 · `daemon` 1,602 · `projectlifecycle` 1,546 |
| Provider and live machinery | `worker` 2,917, `interactiveserve` 1,850, `codexserve` 1,085, `opencodeclient` 1,009, `claudeserve` 858, `acpclient` 437, `terminallaunch` 179, `sessionbind` 120, `claudetail` 76, `sessioncache` 42, `brokeridentity` 36, `claudepath` 29, plus `daemon/connectors.go`. Total ≈ 8,800 |
| CLI surface | 131 command paths. `invocation` 18, `runtime` 15 and `live` 3 together make 36 (27%) |
| MCP surface | 34 tools. 15 of them (44%) are invocation, runtime or provider tools. None are document tools |
| Fix commits since 2026-08-01 | 196. By package: `app` 43, `tui` 41, `worker` 14, `interactiveserve` 9, `service` 7, `codexserve` 7, `protocol` 6, `sessionbind` 5, `projectlifecycle` 5 |
| Usage in this project (297 events) | documents 109 (91 updates), tasks 130 (20 renewals), messages 33. Invocations, runtimes, artifacts, decisions, drafts and env values: 0 |
| Usage in Little Systems (1,078 events) | 1 invocation, 0 online runtimes (survey `agc-survey-2026-12`) |
| Personal state blob | 222,283 bytes at 311 events, stored twice (`personal-authority.db` and `personal-projection.db`) |
| Time for a simple read | ≈ 35 ms (`ob task show`), at today's size |
| Daemons observed | 5 running, including 4 for deleted or re-initialized throwaway projects, more than 12 hours old, still on old build `6b9ed6a`, ≈ 27 MB each. 8 socket files, 3 of them stale |

## 4. Defect and edge-case inventory

Severity is rated as follows:
- **High:** can lose or corrupt data, or block work.
- **Medium:** degrades reliability or security under realistic conditions.
- **Low:** hygiene.

| ID | Severity | Finding | Pointer or reproduction |
| --- | --- | --- | --- |
| D1 | High | **Profile config updates race.** Every agent's profile for every project is in one machine-wide `config.json`. It is updated from 10 call sites by loading it, changing it and saving it, with no lock and a fixed temporary file name (`config.json.tmp`). Parallel agents can lose each other's updates, and two simultaneous saves can leave a mixed file. This is a direct contributor to the profile conflicts in owner item 6. | `internal/identity/identity.go:613-649` |
| D2 | High | **Team sync can stop permanently.** Sync pulls up to 500 events per page, but the client rejects responses over 8 MB. Document updates carry the full body (survey: median 10 KB, max 57 KB), so one page can exceed the cap. The page size never shrinks, so every later sync fails the same way. | `internal/daemon/daemon.go:23,433`; `internal/remote/client.go:20,133-139` |
| D3 | Medium | **Every operation costs the whole project.** Personal writes re-serialize the full state twice. Every read sends and parses the full state. Team writes load every projection row and diff every entity under the project lock. The cost grows with history even when a command touches one task. | `personalauthority/engine.go:150-264`; `localcache/cache.go:132-197`; `authority/postgres_projection.go:26,197` |
| D4 | Medium | **Daemons never exit.** There is no idle shutdown. A daemon keeps running after its project folder is deleted or re-initialized, and after `ob` is upgraded, so stale builds keep serving. Socket files are left behind. | Observed in this audit, see section 3; `internal/daemon` |
| D5 | Medium | **Rate limiting happens before authentication.** The per-actor limit is keyed on the unverified `command.Actor` field, before the signature is checked. Anyone holding the shared bearer token can use up a named agent's write quota. | `internal/authority/http.go:242-251` |
| D6 | Medium | **The authoritative database lives in a folder named `cache`.** `.outbuild/cache/personal-authority.db` is the only source of truth in Personal mode. Clearing a "cache" folder deletes the project's history. | `internal/runtimeinit/runtimeinit.go:43` |
| D7 | Medium | **Every document update stores the whole body.** This is 91 of 297 events here. It inflates the log, drives D2, and pushes agents to append dated sections rather than edit in place (survey P4 and P5). | `model.DocumentPayload`; event log |
| D8 | Medium | **Errors are silently dropped during state copies.** `cloneState` ignores marshal and unmarshal errors. A failure there produces a partial `before` state, and the diff then treats it as "everything changed". The cache also drops `json.Marshal` errors (`localcache/cache.go:182-184`). | `authority/postgres_projection.go:19-24`; `localcache/cache.go:182-184` |
| D9 | Medium | **Core packages depend on optional features.** `daemon`, `doctor` and `tui` import `interactiveserve`, and `sessionbind` imports `worker`. The live machinery cannot be removed without touching the core. | `go list` graph, section 5 |
| D10 | Medium | **Test results depend on the environment.** 47 `internal/app` tests fail when run inside a Claude Code session, with identical failures on `be3be95`, because ambient provider variables change how the signer is resolved. | R1 test run; `internal/app/*_test.go` |
| D11 | Low | **Recovery code is never called.** `localcache.Cache.Rebuild` has no callers, and `model.Integrity.UnknownEvents` is never written. | `docs/backlog.md`, "Unwired / vestigial code" |
| D12 | Low | **Replayed events keep a local timestamp.** `replay()` in the Team authority returns the stored time in the database session's time zone. The display path already converts to UTC. | `authority/postgres.go:469` |
| D13 | Open, not re-verified | Team-mode project deletion is not recovered after a lost response. Verification receipts are not yet tied to their events and the expected history endpoint. | `project-context`, open audit items |
| D14 | Open | Nobody has yet checked that every list, search and history output is bounded and uses consistent cursors. | `docs/backlog.md`, "Stabilization areas not yet started" |

## 5. Package verdicts

- **Keep:** essential and healthy.
- **Simplify:** essential, but needs the R7 changes.
- **Remove:** cost exceeds value.

| Package | Lines | Verdict | Reason |
| --- | --- | --- | --- |
| `controlplane` | 411 | Keep | Commands, events, receipts and hashes. The foundation, used by 21 packages. |
| `model` | 1,196 | Keep, slim | Records and payloads. Drops payloads for removed features. |
| `protocol` | 1,744 | Keep | The single rules engine. Split by entity in R7 so validation can read only the entities it needs. |
| `projection` | 680 | Keep | Shared event application. Wire up `UnknownEvents` (D11). |
| `personalauthority` | 416 | Simplify | Replace the state blob with the same per-entity tables as Team mode (D3, D6). |
| `authority` | 2,110 | Simplify | Load only affected rows, remove `cloneState` and the global diff (D3, D8), authenticate before rate limiting (D5), UTC session (D12). |
| `localcache` | 539 | Simplify | Team mode only. Personal mode stops running a duplicate cache (D3). Byte-bounded sync (D2). Wire or delete `Rebuild`. |
| `daemon` | 1,602 | Simplify | Idle exit, version check, cleanup on project removal (D4). Remove the invocation-delivery dispatcher when the live layer goes (D9). |
| `daemonclient`, `remote` | 416 | Keep | Thin transports. Add targeted read endpoints. |
| `service` | 1,293 | Simplify | Add targeted reads (task, inbox, attention, document) in place of full `State()`. |
| `identity` | 674 | Simplify | Replace the single global config with locked per-project files. The rest is redesigned in R5 (D1). |
| `store`, `runtimeinit`, `projectlifecycle` | 2,137 | Keep, simplify | Move the authoritative database out of `cache/` (D6). Lifecycle code stays. |
| `durablefs`, `failure`, `buildinfo`, `doctor` | 481 | Keep | Small utilities. `doctor` loses its `interactiveserve` checks. |
| `draftstore` | 218 | Keep (owner decision 2026-12-11) | Drafts stay. |
| `onboarding` | 82 | Replace in R8 | Free-text instructions become skills. |
| `mcp` | 684 | Rebalance in R8 | Add document, task-lifecycle, message-obligation and attention tools. Drop the live and runtime tools. |
| `app` | 6,749 | Simplify | Commands follow the slimmer surface. Make tests independent of the environment (D10). |
| `cliui` | 766 | Keep | Output rendering. |
| `tui` | 7,389 | Keep, simplify (owner decision 2026-12-11) | Stays as the cross-platform control room. Drop its live, interactive and invocation views; 41 fix commits make it an R7 reliability target. |
| `wasmdemo`, `cmd/outbuild-tui-wasm` | 1,334 | Keep (site) | Marketing demo. Not backend. |
| `interactiveserve` | 1,850 | Remove | PTY injection for live sessions. Rarely or never used, 9 fix commits, and it couples into the core (D9). |
| `claudeserve`, `codexserve`, `claudetail`, `claudepath`, `brokeridentity`, `sessioncache` | 2,126 | Remove | Live brokers and session viewers (the `live` and `*-live` adapters). |
| `acpclient`, `opencodeclient` | 1,446 | Remove | ACP and OpenCode server adapters. |
| `worker` | 2,917 | Remove (owner decision 2026-12-11) | Invocations are removed, so the workers that run them go too. |
| `sessionbind` | 120 | Remove in R5 | Session binding is replaced by the R5 identity model. |
| `terminallaunch` | 179 | Remove | Launches provider terminals for live sessions. |
| `releaseverify`, `cmd/outbuild-verify` | 138 | Keep | Verified installation. |
| `contamination`, `testsupport` | 142 | Keep | Test only. |

**Net effect if all removals are confirmed:** about 8,000 to 9,000 fewer lines (roughly 20%). That is about 30 fewer CLI commands, about 15 fewer MCP tools, and the packages that drew about 40 of the 196 fix commits since August.

## 6. Target architecture

The principle is the fewest moving parts that keep the guarantees: signed intent, a hash-chained history, idempotent retries, and Personal and Team modes.

```mermaid
flowchart LR
  A["CLI · MCP · TUI · desktop · skills"] --> S["service<br/>sign once; targeted reads"]
  S -- socket --> D["daemon<br/>short-lived, version-checked,<br/>exits when idle"]
  D --> E["engine<br/>(one implementation, two SQL dialects)"]
  E --> T[("events (append-only)<br/>+ per-entity current rows<br/>SQLite in Personal · PostgreSQL in Team")]
  E --> R["protocol + projection<br/>(validate and apply per entity)"]
  D -. "Team mode only" .-> C[("local cache<br/>byte-bounded sync")]
```

1. **One storage engine, two SQL dialects.** Personal and Team use the same schema: an append-only event table plus one current-state row per entity, as Team mode already has. A write runs in one transaction. It loads only the rows the command touches, validates, appends the event, and upserts only those rows. This removes the state blob, the duplicate Personal cache, `cloneState` and the global diff (D3, D6, D8).
2. **Targeted reads.** Add service and daemon endpoints for task, task list (filtered and paged), inbox, attention, document and history. Keep full `State()` only for export and the TUI overview. This also covers the bounded-listing item (D14).
3. **A short-lived daemon.** The daemon:
   - exits after an idle timeout
   - is replaced automatically when its build ID differs from the client's
   - is cleaned up when its project is removed or re-initialized
   - stores its socket per project and removes it on exit

   (D4)
4. **Smaller documents in the log.** Record document edits as section patches, with a version check, against a stored body. Large bodies become content-addressed blobs referenced by hash, so events stay small and sync stays under its byte limit (D2, D7).
5. **Byte-bounded sync.** Page by bytes as well as by count, and shrink the page when a response hits the cap (D2).
6. **Authenticate before rate limiting.** Verify the command signature, or at least that the actor exists and its key fingerprint matches, before charging that actor's quota. Unauthenticated traffic is limited by token or IP (D5).
7. **Identity without shared mutable state.** Per-project, file-locked profile storage replaces the single global `config.json` (D1). The agent-isolation model itself is decided in R5.
8. **No live, interactive or invocation layer.** Invocations, runtimes, invocation policies, workers, PTY injection, live brokers, ACP and session viewers are removed in R4 (owner decision 2026-12-11). Env values are removed too. Drafts and artifacts stay.
9. **The same work through every surface.** CLI and MCP expose the same core operations. Contract tests run each workflow through both and compare results, which also closes a stabilization item in the backlog.

## 7. What R4 and R7 inherit

- **R4 (prune):** remove the packages marked *Remove*, plus invocations, runtimes and env values from `model`, `protocol`, `projection`, both authorities, CLI, MCP and TUI. First break the D9 coupling (`daemon`, `doctor` and `tui` imports of `interactiveserve`, and `sessionbind` → `worker`). Retire the removed commands with clear errors that point to the replacement.
- **R5 (identity):** D1 is fixed by R5's storage change. Section 6.7 is the starting constraint.
- **R7 (restructure):** sections 6.1–6.6 and 6.9. Fix D2–D3, D5–D8 and D10–D14, and use D3's timings as the baseline.
- **Owner decisions (2026-12-11):**
  - **TUI:** kept.
  - **Invocations:** removed, together with runtimes, invocation policies, workers and the delivery dispatcher.
  - **Env values:** removed.
  - **Drafts and artifacts:** kept.

  These replace the "pending R2/R3" qualifiers. R2 and R3 no longer need to measure invocations.
