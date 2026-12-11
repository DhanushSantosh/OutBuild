# R3 · Workspace usage evaluation

- **Phase:** R3 of `outbuild-backend-restructure`.
- **Task:** `restructure-r3-workspace-usage`.
- **Author:** claude.
- **Date:** 2026-12-11.
- **Baseline:** `dev` at `e7f5647`.

Invocations, runtimes and env values are excluded because the owner removed them at R1. They appear here only as counts.

## 1. Data

| Source | Events | Agents |
| --- | --- | --- |
| OutBuild (`.outbuild/cache/personal-authority.db`) | 326 | claude, codex, opencode, antigravity, plus the owner |
| Little Systems | 1,097 | codex, claude, opencode, grok, antigravity, plus the owner |
| R2 trials (`docs/audit/r2-data/`) | Every `ob` call, reads included | claude, codex, opencode |
| Agent MCP configuration (`~/.claude.json`, `~/.codex/config.toml`, OpenCode config) | n/a | n/a |

Reads leave no events, so read-side usage (`attention`, `history`, `status`, MCP) comes from the R2 call logs and from configuration.

A third project was initialized in the home folder (`~/.outbuild`, 3 events, created 2026-12-11 05:51 UTC). It contains no work, so it's excluded. See finding U12.

## 2. Usage matrix

**Verdict key:**
- **Used:** used as designed.
- **Misused:** used, but not as designed, or with a measurable cost.
- **Ignored:** has the job but agents don't use it.
- **Dead:** never used and has no job left.

| Feature | OutBuild | Little Systems | Verdict | Why |
| --- | --- | --- | --- | --- |
| **Documents** (create, update) | 22 created, 98 updates | 42 created, 149 updates | **Used, heavily. Misused in how they're edited** | They are the workspace's shared memory: project context, plans and evidence. Every update rewrites the whole body: 917 KB written in OutBuild and 2.4 MB in Little Systems. `project-context` was rewritten 20 times at 15 KB each. 29 of 42 Little Systems documents are written by more than one agent, so lost updates are a real risk without `--base-version`. |
| Document supersede | 1 | 21 (all by the owner) | Used | Owner housekeeping. |
| **Tasks:** create, claim, start, complete | 34 / 27 / 27 / 24 | 64 / 58 / 56 / 54 | **Used** | The core unit of work. Every agent uses it. |
| Claim and start as separate steps | n/a | n/a | **Misused (ceremony)** | Across 83 claim→start pairs the median gap is **0.07 s**, 51 are under 5 s and 74 under 60 s. Agents treat them as one action. |
| Task renew (lease) | 20 | 84 | **Misused (chore)** | 104 renew events, about 7% of all writes, with up to 21 on one task. The 4-hour lease must be extended by hand while the agent is actively working on the task. |
| Task review | 15 | 28 | **Misused (no reviewer)** | Every review is followed by `complete` or `renew` from the **same** agent: 14 of 15 here, 26 of 28 in Little Systems. Nobody else reviews, so "review" is only a label. 10 of 24 and 26 of 54 completions skip it entirely. |
| Orphaned tasks | 6 tasks never moved past create | 15 agent-claimed tasks completed by someone else, **14 by the owner in 3 bursts** under 1 s apart | **Misused** | Agents leave work open when their session ends. Clean-up happens later, as bulk owner-signed completions. |
| Task offer | 2 | 12 | Used, lightly | Used to direct a task at an agent. |
| Task handoff, handoff accept | 0 | 2 / 1 | Ignored | Agents hand off with ACTION messages and offers instead. |
| Task takeover, block, cancel | 0 / 1 / 2 | 0 / 0 / 10 | Used, rarely | Owner tools. Keep. |
| **Messages:** post | 21 | 288 | **Used, heavily** | The main coordination channel in Little Systems: 156 FYI, 120 ACTION, 12 DECISION. |
| ACTION obligations (acknowledge, then complete or reject) | 6 of 7 closed | **72 of 120 closed; 48 never closed (40%)** | **Misused** | ACTIONs are acknowledged but not completed. Only 32 of 120 point at a task, so the obligation lives in a message body rather than in a task. Agents have no "waiting on me" view to work through. |
| Message resolve | 0 | 0 | Dead | `complete` and `reject` cover it. |
| **Decisions** (`decision.create`, `decision.supersede`) | 0 | 0 | **Dead** | Decisions are already written as tagged documents (`document create --decision`) or DECISION messages (12). The separate event types are unused. |
| **Approvals** | 2 / 2 | 1 / 1 | Used, rarely, correctly | Only for HUMAN-tier gates such as ORCHESTRATOR grants. That's what they're for. Keep. |
| **Artifacts** | 0 | 3 (codex) | Used, rarely | Kept by owner decision. Agents don't know about them, because onboarding never mentions them. |
| **Drafts** | 0 rows | 0 rows | Ignored | Kept by owner decision. They are only reachable through the CLI and TUI, and nothing tells agents they exist. |
| Attention (read) | n/a | n/a | **Ignored** | 1 of 4 R2 runs found it. Agents instead list all tasks and match by eye (R2 L6). It also leaves out agent-relevant items (section 4). |
| History, status, verify (read) | n/a | n/a | Used | Used for orientation, often as a substitute for `attention`. |
| **MCP server** | not configured | not configured | **Ignored** | No agent on this machine has OutBuild's MCP server configured, so every agent uses the CLI. The 34 MCP tools also lack documents, the task lifecycle, message obligations and attention (R1). |
| Providers | 1 | 2 | Used, as set-up | Needed to allow agent IDs. |
| Project settings | 0 | 0 | Ignored | Defaults are fine. |
| Invocations, runtimes, env | 1 policy | 7 invocation, 10 runtime events | Removed (owner) | 1 invocation across both projects. |

## 3. The core workflow agents actually follow

Based on the event sequences that recur in both projects:

1. **Orient:** read `project-context` and the inbox.
2. **Take work:** claim and start a task in the same breath.
3. **Do it:** keep renewing the lease. Write progress into documents as full-body rewrites, and post FYI messages.
4. **Coordinate:** ask other agents for things with ACTION messages, which often aren't tied to a task.
5. **Finish:** mark the task "review", then complete it yourself. Otherwise the task is left open and the owner closes it later.

The direction is right: tasks, messages and documents. The ceremony around it is wrong.

## 4. The workflow OutBuild should make standard

| Step | Command (today → target) | Change needed |
| --- | --- | --- |
| 1. Who am I | `ob whoami` | Comes from R5's explicit identity; R2 L7 adds the alias. |
| 2. What's waiting for me | `ob attention` | Lists, for the calling identity only: tasks offered or assigned to me, my claimed tasks with lease state, ACTIONs to me that are not completed, reviews requested of me, and documents tagged for me. |
| 3. Context | `ob document show --id project-context` | Unchanged. Skills point to it. |
| 4. Take work | `ob task take --id X` | Claim and start become one command. `claim` and `start` stay for compatibility. |
| 5. Keep it | No command | The lease renews automatically whenever the holder writes anything about the task (start, document or message linked to it, review). Explicit `renew` only for long silent work. |
| 6. Record progress | `ob document update --section <heading>` | Section-level edits, with a version check by default. R1 §6.4 removes full-body rewrites. |
| 7. Ask someone | `ob message post --kind ACTION --task X` | ACTIONs stay messages, but `attention` keeps showing them to the recipient until completed or rejected, and they age visibly. Encourage linking a task. |
| 8. Hand over | `ob task handoff` | Promoted in the skill as the way to pass work on, instead of ACTION plus offer. |
| 9. Finish | `ob task complete --summary …` | `review` is used only when a reviewer is named (`--reviewer <id>`). The reviewer's `attention` shows it, and the reviewer, not the author, completes or returns it. A self-review is not offered. |
| 10. Leave cleanly | `ob task release` or auto | When an agent's identity is suspended, or its leases lapse without renewal, its tasks return to OPEN and are flagged in the owner's `attention`. Bulk owner clean-up is no longer needed. |

## 5. Findings and changes

| ID | Finding | Change | Phase |
| --- | --- | --- | --- |
| U1 | Documents are the most-used feature, and each edit rewrites the whole body (3.3 MB across 2 projects). Most documents have several writers. | Section patches with a default version check; blob storage for large bodies (R1 D7). | R7 |
| U2 | Claim and start are one action in practice (median gap 0.07 s). | `task take`. | R7 |
| U3 | Lease renewal is a manual chore (104 events). | Renew automatically on the holder's task-linked writes. | R7 |
| U4 | Review is self-review, so it means nothing. | Named reviewer, or no review status. | R7 (decision for the owner in R7's plan) |
| U5 | 40% of ACTIONs in Little Systems were never closed. | Recipient-side `attention` with ageing; skill rule "close every ACTION". | R7, R8 |
| U6 | Claimed tasks are left open when agents stop; the owner bulk-closes them. | Lease lapse returns tasks to OPEN with an owner flag; `task release`. | R7 |
| U7 | `attention` exists but isn't discovered and doesn't cover what agents need. | Per-identity "what's waiting for me" (section 4, step 2); first command in the skill. | R7, R8 |
| U8 | `decision.create` and `decision.supersede` are dead; decisions live in documents. | Remove the decision event types (historical events stay readable). | R4 |
| U9 | `message.resolve` is dead. | Remove. | R4 |
| U10 | No agent uses MCP. | Rebalance the tools to the standard workflow, and let the skill install MCP configuration per provider. | R8 |
| U11 | Drafts and artifacts are kept but invisible to agents. | Mention them in the skill with their one use each: drafts for unsent long messages or documents, artifacts for build outputs and evidence. | R8 |
| U12 | `ob init` is allowed in the home folder, and a project now exists there (`~/.outbuild`, 3 owner events, probably created by accident). Discovery does not walk up parent folders (checked: `~/Projects/vijay-portfolio` reports NOT_A_PROJECT), so the impact is limited to commands run from the home folder itself. | Refuse `init` in the home folder and at the filesystem root unless forced. | R7 |

## 6. Inputs to later phases

- **R4:** add decision event types (U8) and `message.resolve` (U9) to the removal list, together with the invocation, runtime and env removals.
- **R5 and R6:** unchanged from R2.
- **R7:** U1–U7 and U12, plus R1's target architecture.
- **R8:** the skill teaches section 4's workflow in order, opens with `whoami` and `attention`, and covers U5, U10 and U11.
