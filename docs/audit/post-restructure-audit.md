# Post-restructure audit

This audit checks the codebase after R1 to R8 against the target module map in [R1](r1-architecture-audit.md) sections 5 to 7. The starting point is `dev` at `dfc631c`, which includes R7 ([R7 report](r7-backend.md)) and R8.

## Method

- Mapped every package's size and importers, and compared each against its R1 verdict.
- Ran `deadcode` (golang.org/x/tools v0.52.0) from the production entry points (`./cmd/...`) and again with tests included.
- Listed top-level types, constants, variables, and struct fields that nothing references.
- Read and confirmed each candidate before removing it. A candidate was kept when tests in another package use it, when it is the only build of a platform-specific file, or when it is part of signed history.

## Package map against R1

Every package R1 marked for removal is gone: `interactiveserve`, `claudeserve`, `codexserve`, `claudetail`, `claudepath`, `brokeridentity`, `sessioncache`, `acpclient`, `opencodeclient`, `worker`, `sessionbind`, and `terminallaunch`.

Every remaining production package has at least one non-test importer. Test-only packages (`contamination`, `testsupport`, `protocol/protocoltest`) are imported only from tests.

| Area | Packages | Status |
| --- | --- | --- |
| Core protocol and state | `controlplane`, `model`, `protocol`, `projection` | Kept as R1 planned. Widely imported. |
| Authorities | `personalauthority` (Personal), `authority` (Team, PostgreSQL) | Kept as R1 planned. |
| Daemon and clients | `daemon`, `daemonclient`, `remote`, `service` | Kept. The Personal daemon now reads the authority directly. |
| Local storage | `localcache`, `draftstore`, `store`, `durablefs` | Kept. `localcache` is now Team-only, as R1 planned, and lost its duplicate draft store. |
| Project lifecycle | `runtimeinit`, `projectlifecycle`, `onboarding`, `skills` | Kept. R8 moved skill installation into the runtime initialization contract. |
| Surfaces | `app`, `cliui`, `tui`, `mcp`, `wasmdemo` | Kept. |
| Support | `identity`, `failure`, `buildinfo`, `doctor`, `releaseverify` | Kept. |

## Removed

| Code | Why it was dead |
| --- | --- |
| `identity.LoadOrCreateHostID`, `LoadHostID`, `readHostID`, and the `host-id` constants | Only the worker runtimes removed in R4 used them. `LoadHostID` was unreachable even from tests. |
| `identity.SaveUserConfig` | Production code uses `UpdateUserConfig`, and the function's own comment said so. Tests now use a local helper built on `UpdateUserConfig`. |
| `identity.UserConfig.CheckUpdates` (`check_updates`) | Nothing reads or writes it. Old config files that contain it still load, because user config decoding ignores unknown fields. |
| `model.IsKnownProvider`, package-level `model.ProviderOf` and `model.ValidateAgentActorID` | These wrappers checked only the built-in providers. Production uses the project-aware `ProviderSet` methods. The actor-ID grammar tests still run against `BuiltInProviders()`. |
| `model.Integrity.Remote` | No backend set it. Nothing in Go, Swift, or the docs read it. |
| `protocol.containsString` | Only its own test used it. |
| `controlplane.DefaultClaimLease`, `MaxClaimLease` | Unused. Leases come from project settings. |
| `daemon.maxRuntimeListeners` | Left over from the removed runtime listeners. |
| `localcache` draft table and `SaveDraft`, `Drafts`, `DeleteDraft` | A second copy of `internal/draftstore`. Both daemon start paths install a real draft store with `SetDraftStore`, so the cache copy only ran as an implicit default that nothing relied on. The daemon now refuses draft requests when no store is installed, instead of falling back silently. |

`tui.RenderForTest` moved into a `_test.go` file, because only the package's own tests call it.

The upgrade path for old caches still works. `projectlifecycle` reads a legacy `drafts` table from `personal-projection.db` with its own SQL and imports the rows into `drafts.db`. `localcache.PurgeProject` still clears a legacy `drafts` table when one exists. Tests seed that table directly, in the on-disk format older projects have.

## Kept on purpose

| Code | Reason |
| --- | --- |
| `cmd/outbuild-tui-wasm` `encodeWindowSizeEvent` | Used by the `js/wasm` files, which a native `deadcode` run does not see. |
| `identity.AgentMarkerVariables` | Tests in `internal/app` use it to clear provider variables (R7 D10). |
| `skills.MCPTools`, `skills.Commands` | The MCP and CLI parity tests check the skills against them. |
| `TaskClaimed.OfferID`, `MessageResponse.Note`, `AgentRevoked.EndpointID`, `ApprovalResponse.Note` | Nothing writes these today. They are part of the signed event payload format, so removing them belongs with a protocol version change rather than a cleanup. Payload decoding ignores unknown fields, so old events would still replay after such a change. |
| `host_id` and `agent_runtimes` in `authority/schema.go` | Historical PostgreSQL migrations must stay. |

## Deviations from the R1 target

1. **Personal mode ran a duplicate cache. Fixed in this audit with owner approval.** R1 section 6.1 says `localcache` should be Team-only (D3). `daemon.Run` used to open `.outbuild/cache/personal-projection.db` in both modes and served state and history from it, while `personalauthority` held the same events in `.outbuild/data/authority.db`. In this repository's own project, both files held the same 470 events, about 2 MB each. See [Personal mode without a cache](#personal-mode-without-a-cache).
2. **`outbuild history --actor` shadows the global `--actor`.** On `history`, `--actor` filters by signer rather than choosing who acts. `ob --actor owner history` therefore lists only the owner's events. Renaming the filter to `--signer` would remove the clash. This has been reported to codex.
3. **Vendored code weight.** `third_party/go-winio/upstream` is a full copy of go-winio v0.6.2, about 11,000 lines of non-test Go, kept for a one-file fix in `pipe.go` (see its `PATCH.md`). Only `daemon/listener_windows.go` and `daemonclient/dial_windows.go` import it. It is an intentional maintenance cost until upstream releases the fix.
4. **The `js/wasm` demo is not built in CI.** `GOOS=js GOARCH=wasm go build ./cmd/outbuild-tui-wasm` fails on unchanged `dev`, because the `modernc.org/sqlite` dependency reaches it through `service` and `localcache`. The CI cross-build covers only the native commands. Native tests for the package pass.

## Personal mode without a cache

- `daemon.NewPersonal` serves a Personal project straight from `personalauthority.Engine`. State, scoped state, views, history pages, and verification all read the project database. Commands no longer apply events to a second store, and sync does nothing in Personal mode.
- `personalauthority.Engine.VerifyRange` is new. It checks sequence continuity, hash links, event hashes, and receipt signatures in `authority.db`. Before this change, `outbuild verify` in Personal mode checked the cache's copy of the history instead.
- `daemon.Run` opens `localcache` only in Team mode. `outbuild init` no longer creates `.outbuild/cache/`.
- Existing projects clean up automatically. When a Personal project still has `personal-projection.db`, the project inspection adds an automatic `projection_cache` action. Every project command runs automatic actions after stopping the daemon. The upgrade first imports any drafts from the old cache into `drafts.db`, then deletes the cache file and its `-wal` and `-shm` sidecars. Signed history is not touched. Personal projects no longer track a cache schema version.
- `runtimeinit.ProjectionPath` is now `LegacyProjectionPath`, used only to find and remove old copies.
- `wasmdemo` keeps its in-memory cache, because the browser demo has no Personal authority database.

## Verification

- `go build ./...`, `go vet ./...`, `gofmt -l`, and `staticcheck ./...` report nothing.
- `go test -count=1 ./...` and `go test -race -count=1 ./internal/...` pass, with provider and OutBuild environment variables cleared.
- The PostgreSQL suites for `internal/authority` and `internal/app` pass against a fresh database.
- `npm run docs:generate:check` and `npm run docs:check` pass.
- After the removals, `deadcode ./cmd/...` reports only the four entries kept on purpose above.
