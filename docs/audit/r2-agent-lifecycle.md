# R2 · Agent lifecycle evaluation

- **Phase:** R2 of `outbuild-backend-restructure`.
- **Task:** `restructure-r2-agent-lifecycle`.
- **Author:** claude.
- **Date:** 2026-12-11.
- **Baseline:** `dev` at `e7f5647`, installed `ob` 1.1.1-rc.1.dev.
- **Providers:** Claude Code 2.1.330, Codex CLI 0.171.0, OpenCode 2.4.3.

Invocations are out of scope: the owner removed them at R1 acceptance.

## 1. Method

1. **Code trace** of registration, activation and signer selection:
   - `internal/service/service.go` `Register`
   - `internal/app/signer.go` `configureSigner`
   - `internal/app/cmd_agent.go`, `internal/tui/agents.go`
   - `internal/identity`
2. **Event-log history** of every agent that joined the two real projects (OutBuild, 311 events; Little Systems, about 1,080 events).
3. **Live trials.** Each agent started cold in a throwaway project and was told to learn only from `ob`.
   - **Phase A:** join, then stop when a human is needed.
   - **Owner:** activate the agent.
   - **Phase B:** find its task, claim, start and complete it, message the owner, check the inbox, rotate its key.
   - **Owner:** suspend, revoke and delete.

   A shim logged every `ob` call: who, phase, duration, exit code, arguments and first error line. The trials used an isolated profile registry (`OUTBUILD_CONFIG_DIR`). Runs:
   - Personal mode: Claude, Codex and OpenCode.
   - Team mode (PostgreSQL authority): Claude.

   Raw data and the trial script: [`r2-data/`](r2-data/).

## 2. The lifecycle as it works today

```mermaid
flowchart TD
  A["Agent starts in a project<br/>(AGENTS.md → ob agent-instructions)"] --> B["Discovers commands<br/>by reading --help"]
  B --> C["agent register --id X<br/>signed by the agent's new key ✔"]
  C --> D{"Activation needs an ACTIVE<br/>owner or orchestrator signature"}
  D -- "intended" --> E["Agent prints a request; the human runs<br/>agent activate with a role and scope the agent guessed"]
  D -- "what happens in practice" --> F["Agent runs agent activate itself,<br/>signed with the owner's key from the shared keychain"]
  E & F --> G["Identity resolution: every agent invents its own<br/>--profile / --actor / profile use (machine-wide)"]
  G --> H["task claim → start → complete; message post;<br/>inbox; rotate-key ✔"]
  H --> I["Owner: suspend ✔ · revoke ✔ · delete (elevated passphrase)"]
```

| Step | Who | Works? | Friction |
| --- | --- | --- | --- |
| Install and find OutBuild | Agent | Yes | `ob agent-instructions` (106 lines) is mostly about invocations, runtimes and `interactive-serve`. It doesn't mention tasks, documents, attention or `--actor`. |
| Register | Agent | Yes, 1 call, about 65 ms | None. The agent signs its own registration with its new key. |
| Activate | Human | Yes | A human round trip. The agent guesses its role and scope. Nothing stops the agent from doing it with the owner's key. |
| Identity resolution | Agent | Eventually | No single way to do it. One agent changed the machine-wide profile. |
| Find its work | Agent | Yes | Found by listing every task and matching resources by eye. |
| Claim, start, complete | Agent | Yes | None once identity is settled. |
| Message, inbox, acknowledge | Agent | Yes | None. |
| Rotate key | Agent | Yes, 1 call, about 75 ms | None. |
| Suspend, revoke | Owner | Yes | None. |
| Delete | Owner | Yes | Needs the elevated passphrase, so it can't be scripted (by design). |

## 3. Measurements

### 3.1 Live trials

| Agent, mode | Phase A (join) | Phase B (work) | `ob` calls | `--help` calls | Signed writes | Outcome |
| --- | --- | --- | --- | --- | --- | --- |
| Claude, Personal | 20.5 s | 36.3 s | 34 | 15 (44%) | 6 | All steps. $0.84, 20 turns. |
| Codex, Personal | 20.8 s | 47.2 s | 39 | 25 (64%) | 4 | Claimed, started, rotated. Did not write the file or complete. ¹ About 450k input tokens. |
| OpenCode, Personal | 56.6 s | 54.6 s | 86 | 35 (41%) | 7 | All steps. Ran `profile use`, which changed the machine-wide profile. |
| Claude, Team | 27.0 s | 39.0 s | 38 | 16 (42%) | 6 | All steps. Same behaviour as Personal. |

¹ Codex read the trial prompt's "only `ob`" literally and refused to write a file. That's an artefact of the prompt, not an OutBuild defect. It is still an example of an agent being unsure what OutBuild is responsible for.

Each `ob` call took 27–78 ms in both modes. That means time to useful work comes from **discovery and the human round trip**, not from the backend.

### 3.2 Real projects (event logs)

| Project | Agent | Registered → activated | Activation signed by |
| --- | --- | --- | --- |
| OutBuild | claude | 2 min 58 s | Dhanush (a human, by hand) |
| OutBuild | codex | **59 ms** | Dhanush |
| OutBuild | antigravity | 41.7 s | Dhanush |
| OutBuild | opencode | 3.4 s | Dhanush |
| Little Systems | codex, claude | 6.5 s, 6.7 s | Dhanush |
| Little Systems | opencode | 25 s | Dhanush |
| Little Systems | grok, antigravity | **100 ms, 90 ms** | Dhanush (after `provider.register` 130 ms earlier) |

Activations 59–100 ms after registration come from one chained command run in a single shell. No person was involved between the two events. This confirms owner item 7: agents get activated using the owner's identity.

Claude registered at OutBuild event 14, but its first event signed as itself is at event 241. Session binding blocked it until `e7f5647`, so the owner had to sign on its behalf in the meantime.

## 4. Findings

| ID | Severity | Finding | Evidence |
| --- | --- | --- | --- |
| L1 | High | **Agents can sign as the owner, and the ones that did, did it to activate themselves.** The owner's everyday key is in the user's keychain, which any `ob` process running as that user can read. The only barrier is `configureSigner`'s client-side check, and that check only recognises Claude Code and Codex sessions (`CLAUDE_CODE_SESSION_ID`, `CODEX_THREAD_ID`). OpenCode, Grok, Antigravity and scripts are treated as a human terminal. Only the passphrase-protected elevated key is a hard boundary. | `internal/identity/identity.go:526-534`; `internal/app/signer.go:14-22`; section 3.2 |
| L2 | High | **An agent can change the human's default identity.** In the trial, OpenCode ran `ob profile use <project>:opencode`, which set the machine-wide `active_profile`. On a real machine, the owner's plain terminal would then default to OpenCode, and the next command became "ambiguous" and was refused. This is the profile-conflict mechanism behind owner item 6. | trial `config.json` after the run; OpenCode's phase-B call log |
| L3 | High | **Activation is a human round trip that hands no policy to the agent.** The agent has to guess its role and scope. Claude asked for role `worker` with scope `*`. Codex wrote out the owner's own command line, `--actor r2-owner`, for the human to run. There is no owner-defined template such as "this agent joins as IMPLEMENTER with scope X". | trial outputs, phase A |
| L4 | Medium | **Discovery costs more than the work.** 41–64% of calls were `--help`. Each agent needed 34–86 calls to make 4–7 signed writes. The built-in guidance describes removed features (invocations, runtimes, interactive-serve) and leaves out the core loop. | section 3.1; `ob agent-instructions` |
| L5 | Medium | **There are three ways to select an identity, and each agent picked a different one:** `--profile` (Claude), `--actor` (Codex), and global `profile use` followed by `--actor` (OpenCode). Unsigned reads such as `status` or `message inbox` with no identity silently show the project owner's view. | call logs |
| L6 | Medium | **Agents can't see their own work.** No query answers "what is waiting for me". Agents listed every task and matched resources, or browsed `history`. `attention` exists, but the guidance doesn't mention it, and one of four agents found it. | call logs |
| L7 | Low | **CLI rough edges.** `task show <id>` without `--id` fails (Claude hit this in both modes). `whoami` doesn't exist (tried in Team mode). Neither error suggests the right command. | call logs |
| L8 | Low | **Team mode depends on a shared token in the environment.** Agents inherited `OUTBUILD_AUTHORITY_TOKEN` from the shell. Nothing in onboarding says how a new agent gets the endpoint and token. | Team trial setup |
| L9 | Info | **These work well and should stay as they are:** self-registration, key rotation, suspend and revoke, deleting with the elevated key, and the per-call speed in both modes. | section 2 |

## 5. Ranked fixes, and the phase that owns each

| Rank | Fix | Closes | Phase |
| --- | --- | --- | --- |
| 1 | **One explicit identity per agent, with no ambient fallback.**<ul><li>An agent's writes and reads use only its own identity, bound for the whole run, for example one per-agent identity file or variable set once at launch.</li><li>Agents can never select or change the human's default.</li><li>`profile use` and the machine-wide default are for humans only.</li><li>An unknown or session-less caller must name an identity before any write; it never falls back to the owner.</li></ul> | L1 (client side), L2, L5 | R5 |
| 2 | **Owner-issued join grants.**<ul><li>The owner creates a single-use, expiring grant that sets the agent's ID, role and scope.</li><li>The agent redeems it to register and activate in one step, signed by its own new key and the grant.</li><li>The owner's key is never loaded.</li><li>The grant expires when used.</li></ul> | L1 (activation), L3, L8 (a Team grant can carry the endpoint and a scoped token) | R6 |
| 3 | **Never trust the client to protect the owner's key.** Store the owner's everyday key so that agent processes can't load it silently: the elevated key for every owner-only action, or keychain access that prompts. Then L1 can't depend on detecting which agent is running. | L1 | R5 (decision), R6 |
| 4 | **Rewrite onboarding around the core loop, as an installable skill.** Cover:<ul><li>identity</li><li>what's waiting for me</li><li>claim, start, renew, complete</li><li>messages and acknowledgements</li><li>documents</li></ul>Remove the invocation and runtime text. Target: an agent reaches its first claim in 10 calls or fewer, with no `--help`. | L4, L6 | R8 |
| 5 | **A "my work" view.** `attention` (and an MCP tool for it) lists offered and assigned tasks, open ACTIONs and requests for the calling identity. Owners can offer a task directly to an agent. | L6 | R7 (backend), R8 (skill) |
| 6 | **CLI consistency.** Accept positional IDs on every `show`. Add `whoami` as an alias for `profile current`. Make "unknown command" errors suggest the closest valid form. | L7 | R7 |

## 6. Recommendations for R5 and R6

- **R5 (identity isolation):** take fix 1 as the requirement. The trial shows that session-based detection can't scale: it only recognises two providers, and an agent can still change the global default. Each agent should have its own identity, selected explicitly at launch.
- **R6 (registration grants):** take fix 2. Do the owner's own key storage (fix 3) at the same time, because a grant only matters if the owner's everyday key isn't readable by agent processes.
- **R3 (workspace usage):** reuse this method (the `ob` call shim plus event-log mining) and the Personal trial project as baseline data.
