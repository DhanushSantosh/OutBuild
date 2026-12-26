# OutBuild for Mac · D1 research and D2 interaction proposal

Decision pending before D3. This describes a proposal against the restored unified-search preview at 19b8c84. It supersedes the proposed flow in [the preview notes](macos-workspace-flow.md) for design exploration only. Neither discarded design is a visual starting point.

## D1 · What brings someone back?

A person often returns after an agent has worked independently. They need to see what changed, judge evidence and give the next instruction without rebuilding the story from several lists. An agent in OutBuild is a participant. Last recorded activity cannot tell us whether a model is running or available.

Evidence and limits

- The [R3 study](../audit/r3-workspace-usage.md) covered 1,423 events across two projects before restructuring. Documents had 247 updates, and 29 of 42 Little Systems documents had multiple authors. Reading, comparing and recovering edits deserve dedicated space.
- Little Systems had 48 of 120 ACTION messages left unresolved. Only 32 referenced a task. In a later sample of the 31 messages returned by `outbuild message inbox --actor codex --json` here, 16 of 17 ACTIONs and 10 of 14 FYIs had a task ID. Different scopes and dates preclude a trend claim. Support both a standalone request and a task with several requests.
- Of 36 tasks returned here before this study, 30 were complete and four cancelled. A returning owner needs to find past decisions even when there is nothing pending. Never make a blank queue the only way back in.
- These are activity records, not a Mac usability test. The owner’s repeated review, follow-up, approval and reassignment sequences are scenarios to test. We do not know yet whether most returns begin with reading or acting.

### What to borrow

| Reference | Apply to OutBuild | Boundary |
|---|---|---|
| [ChatGPT projects](https://help.openai.com/en/articles/10169521-projects-in-chatgpt) | Keep recent work and search scoped to a recognizable project | Show the signing identity separately from project membership |
| [Claude artifacts](https://support.claude.com/en/articles/17153992-what-are-artifacts-and-how-do-i-use-them) | Keep a request accessible while reading the evidence beside it | A governed document has its own version and author |
| [Linear Inbox](https://linear.app/docs/inbox) | Select a request, inspect its source and return to the same queue position | Reading, acknowledging and completing are separate events |
| [Apple Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) | Use native navigation and control materials around quiet reading surfaces | Leave rows, code and prose free of glass overlays |

### Where the current preview loses the story

[Overview](../../apps/desktop/macos/Sources/OutBuildDesktop/Views/WorkspaceOverviewView.swift) filters inbox entries and tasks owned by the actor, then previews five requests. [AttentionFor](../../internal/model/workspace.go) also knows about offers, handoffs, reviews assigned to someone other than the task owner, blocked work and lapsed leases. A visible approval may be the actor's own pending request. A badge derived from every visible record would overstate what that person can do.

## D2 · Open the work where the question arose

**Recommend a project Inbox with a “Needs You” filter as the first landing place.** Reopen the last reading or editing position on subsequent launches. A quiet count takes you back to Needs You without pulling you away from a draft. No separate Overview stop. A new empty project instead offers “Add an agent”, “Write project context” and “Create a task”. Opening an existing project never requires setup to read verified local data.

### Walkthrough for the first native prototype

1. You return to a document mid-paragraph. Inbox shows one request. Open it to read “Claude requested your review of Team join recovery”. The task still belongs to Claude. The request says what changed and who needs to respond.
2. The task opens with the requested decision in view. Its history shows the failed check, follow-up and latest evidence when explicitly linked. Open the cited document beside the request, or navigate forward on a narrow window. Show its version. Back returns to the same request.
3. Choose “Ask for changes”. A composer already targets Claude and references the task. Review project, sender and recipient before sending. This posts an ACTION and leaves the review state intact. Never imply an external agent started working.
4. When a response arrives, inspect it in place. A reply does not complete the task. Show only valid operations for the current actor. If a separate privileged approval is required, open its exact scope and consequences before signing.
5. Return to the original paragraph with the insertion point preserved. If the remote version changed, retain the local text and offer comparison before resubmission.

For an unrelated request without a task, open the full message with sender, recipients and outstanding obligation. Acknowledge leaves it in Needs You until completion or rejection. Offer task creation with a prefilled title and a return path. Keep the original message independently accessible even if the backend cannot attach it retroactively.

### Navigation contract

| Place | Primary question | Interaction |
|---|---|---|
| Project switcher | Where am I working? | Recent, open, create or locate projects. Show path when names collide. Remove from this Mac and delete project are separate flows with explicit consequences. |
| Inbox | What needs me? | Needs You, All Messages, Approvals and Waiting. Show sender, reason and age. Keep approvals accessible after resolution. |
| Work | Who owns what? | Group active tasks by state or owner. Drill into a task with context, linked messages, evidence and history. Offer owner, reviewer and handoff recipient as distinct links. Include completed work in search. |
| Documents | What has the team agreed on? | Project context, recent documents, decisions and drafts. Read at a comfortable width. Open revisions on demand and preserve text across conflicts. |
| Agents | What has this participant done? | Show recorded work, messages, role and last activity. Start a message or offer work here. Put identity and key management behind explicit controls. |
| Activity | What changed while I was away? | Open from the project menu or search. Group verified events by time with links to source. Use a local per-project and per-actor sequence bookmark only when continuity is known. Otherwise show “Recent activity”. |

The first four content destinations stay visible in normal navigation. Activity, project management and settings are secondary. Preserve selection, filters, scroll and back history per project and actor. On switch, close outstanding action sheets, isolate drafts, clear search and revalidate identity before enabling writes. Never restore an armed confirmation.

### What gets a count

- Start from backend attention for the current actor. Count distinct actionable records by type and ID. A blocked task also assigned to me appears once with both reasons. A task and a separate ACTION retain their own outcomes.
- Include outstanding ACTIONs, pending offers, assigned reviews, incoming handoffs, eligible approvals and relevant exceptions. Ordinary in-progress work belongs in Work. A request I cannot approve belongs in Waiting. Check role and current state again before submitting.
- Respect per-section truncation. Show a lower bound and more-results affordance when totals cannot be deduplicated. Never display “All caught up” after a failed or partial load. Keep selection stable during refresh.
- Only join records with explicit references. Label authored events as activity. Do not infer replies from similar subjects, invent document links or promise a complete thread from one actor's inbox.

### Interaction and settings

- ⌘K searches project items and the app's own actions. ⌘F filters locally. Return opens details. CLI commands do not appear in the app ([RFC 0054](../rfcs/0054-mac-app-full-control.md)). Distinguish unloaded results from no matches.
- ⌘, opens native app Settings. Retain appearance, menu bar and CLI location. Propose startup destination, notification categories and previews, text size, shortcut reference and diagnostic export. Validate permissions and implementation cost before promising notifications. Respect system accessibility preferences.
- Project Settings holds profile selection, access policy, providers, verification, storage and maintenance. Moving a project offers Locate. Removal explains local credential effects. Destructive deletion never appears as a fallback for failed removal.
- At full width, allow evidence alongside the request. At compact width, use forward and back navigation. Move secondary controls into native menus, allow wrapping and vertical scrolling, and preserve keyboard focus. Use system typography, the Outward Frame mark and Signal accents for selection. Pair state colors with text and symbols.
- Offline Team mode shows last verified data and its age, with writes unavailable. Preserve drafts and retry explicitly after reconnecting. A stale role, expired offer or changed task triggers refresh with an explanation, never automatic resubmission.

## Checkpoint and validation

Alternative A always resumes the last item. It protects focus but can bury requests. Alternative B always opens Needs You. It favors intervention but disrupts reading. Test the recommended hybrid against both using the same data.

D3 explores three native compositions for the same review sequence. D4 defines shared controls and states. D5 tests one runnable SwiftUI slice before D6 expands to all surfaces, D7 integrates the backend and D8 verifies accessibility and performance. No release work is included.

| Prototype exercise | Pass condition |
|---|---|
| Return to a busy project with a review owned by another agent | Find the review within two selections and identify both roles without opening technical details |
| Read evidence, request changes and return | Correct recipient and task are retained, exactly one message posts, original position returns |
| Acknowledge a standalone ACTION | It remains findable until explicitly resolved |
| Reopen a quiet project or switch between identically named projects | Resume the right item without exposing the other project's draft or signer |
| Work offline, reconnect or encounter concurrent editing | No lost text, misleading success or duplicate write |
| Use keyboard and VoiceOver at minimum width, 900 and 1280+ points | Every primary action is reachable, labels readable and focus restored. Repeat with long names, both appearances, increased contrast, reduced transparency and motion. |

Record first selection, backtracking, time to identify the next action and mistaken outcomes. These are proposed tests, not measured results.

## Capability map

Grouped from [desktop coverage](../../apps/desktop/backend/coverage.json). This allocates command paths for design review. It does not assert native control parity. The coverage file records where each command lives in the Mac app and which ones it leaves out. Transport rules still apply.

Suffixes indicate approval or elevation (`*`), stream (`~`) and terminal or process (`>`). The common outbuild prefix is omitted below.

- **Activity (2)** — `history`, `watch ~`
- **Agents and onboarding (20)** — `agent`, `skill`, `agent env`, `agent list`, `agent register`, `agent rename`, `agent show`, `agent suspend`, `agent-instructions`, `skill install`, `skill list`, `skill show`, `agent activate *`, `agent delete *`, `agent elevate-key *`, `agent grant *`, `agent revoke *`, `agent rotate-key *`, `agent switch-role *`, `agent join >`
- **App and terminal tools (5)** — `update`, `version`, `mcp ~`, `completion >`, `tui >`
- **Documents (12)** — `document`, `draft`, `document create`, `document list`, `document notify`, `document show`, `document supersede`, `document update`, `draft delete`, `draft list`, `draft save`, `draft show`
- **Inbox (14)** — `approval`, `message`, `approval list`, `approval reject`, `approval request`, `approval show`, `attention`, `message ack`, `message complete`, `message inbox`, `message post`, `message reject`, `message show`, `approval approve *`
- **Project Settings (16)** — `project`, `provider`, `archive`, `config`, `doctor`, `export`, `project upgrade`, `project upgrade plan`, `provider add`, `provider list`, `provider retire`, `provider show`, `status`, `verify`, `workspace`, `project delete *`
- **Project switcher and identity (8)** — `profile`, `init`, `profile current`, `profile list`, `profile relocate`, `profile remove-project`, `profile use`, `whoami`
- **Search root (1)** — `outbuild`
- **Work (21)** — `artifact`, `task`, `artifact add`, `artifact show`, `artifact verify`, `task block`, `task cancel`, `task claim`, `task complete`, `task create`, `task handoff`, `task list`, `task lock`, `task offer`, `task release`, `task renew`, `task review`, `task show`, `task start`, `task take`, `task takeover`
