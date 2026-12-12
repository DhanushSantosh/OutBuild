# OutBuild for macOS

## The new workspace

OutBuild opens to **Focus**, where the user can see the next actionable handoff, work already in flight, and decisions awaiting approval. The design puts the project and signing profile above the work. The project switcher, global search and App Settings are always reachable from the top bar. A single navigation strip replaces the permanent sidebar. On a wide window, content adapts to the task so two-pane triage and a focused reading view do not compete for the same space. A narrow window drills from list to detail and gives that detail the available width.

The visual system uses a graphite-green control surface, warm mineral paper, and a bright chartreuse reserved for the current primary action. Text supplies every state label. Focus has a larger editorial title and a single dark decision surface. Queue rows are ruled and quiet. Document text and review evidence are aligned to a readable measure. In SwiftUI, system materials belong on navigation, menus, toolbar and search. Content uses opaque semantic surfaces that work on macOS 15 and with Reduce Transparency.

[Interactive concept](index.html)

## Layout rules

| Available content space | Behavior |
| --- | --- |
| Wide | Show a list and the selected detail together when each reaches its minimum readable width. Open technical evidence beside the detail only when the detail still fits. |
| Medium | Keep navigation and the two panes only where they fit. Evidence moves into an inline disclosure or a separate sheet. |
| Compact | Display a single pane and a labeled back control. Destinations remain reachable from the compact Go To control or native Go To menu. Pressing Back restores list selection, keyboard focus, and scroll position. |
| Short window or large text | Content scrolls independently of the available height. In native sheets, use scrollable content and a scrolling fallback for stacked actions. Move controls into an accessible menu only if they retain the same keyboard path and meaning. |

Measure the **content** available after chrome, panes, and text scaling. Switch layout using content fit, without a hard-coded outer frame or a minimum pane width that can push the reader off-screen. The native target includes a 480 × 360 pt compact window, and must also remain usable under Split View, enlarged text, and short heights. Every control that leaves the canvas has a named, keyboard-accessible route.

## All user surfaces

| Surface | Flow and visual treatment |
| --- | --- |
| First launch and Projects | Start in a project directory with the dominant action **Open Project**. Show recent and missing projects as a list. Offer **New Project**, **Locate Folder**, **Reveal in Finder**, and **Remove from OutBuild** as applicable. Explain local removal and any credential removal in the existing confirmation flow. |
| Focus | Prioritize one actionable handoff or decision. Show signing state and connection above the queues. Empty, read-only, offline, verification failure and loading each get distinct next steps. |
| Inbox | Use paper-like reading with a compact triage column when it fits. Keep recipient, related task, and requested action next to the message. Reply, acknowledge and follow-up controls remain reachable while the body scrolls. |
| Work | Start with grouped task rows. Task detail opens to summary and next valid lifecycle action. Put branch, scope, lease and handoff evidence behind a named disclosure. Keep open, blocked, review and completed states readable by text. |
| Documents and drafts | Use a quiet library with a reading canvas, an editable draft view, a visible revision and a deliberate publish action. Keep local text when a newer version arrives and expose artifact links and version history as evidence. |
| Activity | Show a chronological event list. Open one receipt to inspect actor, signed sequence, affected records and integrity results. Put watch/stream state beside the timeline with pause/resume and no forced scrolling while reading. |
| Team | Use a roster, with a detail view for role, scopes, activity and access controls. Show grant and revoke through the current guarded app/CLI workflow. |
| Approvals | Lead with what is being authorized, by whom and why. Review the request and evidence before an explicit approve or reject. Preserve the existing elevated signing handoff and offer confirmation and recovery states. |
| Project settings | Keep the current project-scoped controls and grouping. Use the common resize, scroll and focus rules for verification, connectivity, lifecycle and diagnostics. |
| Global search and command execution | Search projects, entities and all supported CLI paths from one overlay. Keep All, CLI Commands and This View scopes. Select a result to inspect arguments and signing context. Execution requires the existing explicit Run or Terminal action. |
| App Settings | A dedicated app-wide settings window from the top bar, app menu, and ⌘,. Group Appearance, Accessibility, Startup, Integrations, Search, and CLI & About. Use native grouped forms and flexible label/value layouts. |
| Menu bar, dialogs and feedback | Menu bar exposes critical attention and jumps back to the app. Dialogs use plain titles, an explicit default action, Escape when safe, focus return, and scrollable long content. A receipt or inline error appears near the action that produced it. |

## App-wide settings

| Group | Proposed controls |
| --- | --- |
| Appearance | System, Light or Dark. Comfortable or Compact lists. |
| Accessibility | Larger workspace text, stronger contrast, and a shortcut to the macOS accessibility settings. Respect system Reduce Motion and Reduce Transparency. Larger text reflows content. |
| Startup | Restore last project or start in Projects. Choose Focus, Inbox or Work as the default project landing screen. A restored project opens read-only until a signer is explicitly selected. |
| Integrations | Show or hide menu bar status. Opt in to actionable notifications. Keep system permission and notification state visible. |
| Search | Default scope and a browsable keyboard shortcut reference. |
| CLI & About | Resolved executable, build and compatibility state, Reveal in Finder, diagnostics and update status. Keep checking for updates distinct from installing an update. |

## Accessibility and verification

- Use native semantic headings, groups, controls and selectable rows. Give icon-only actions accessible names. Maintain a reading order that mirrors the work and avoid communicating status by tint alone.
- Verify every operation with Full Keyboard Access and VoiceOver, including switching projects, selecting a signer, returning from compact details, searching, approving and recovering from a failed write. Move focus to the new title after deliberate navigation and return focus to the invoking row or control on Back or Escape.
- Use a 4.5:1 minimum contrast target for ordinary text and a 3:1 target for relevant non-text controls and focus indicators. Check native system appearances with Increase Contrast, Reduce Motion and Reduce Transparency enabled.
- Exercise long titles, paths and errors, larger text, split windows, compact sizes and short heights. Long strings wrap or have a copyable full-value presentation. Sticky actions must leave space for scrolling content and zoom.
- Verify that the desktop and CLI still share the same authority, acting identity and policy. Cover Personal, Team online, Team offline, elevated approval handoff, retries and project switching. Validate shipping SwiftUI with system assistive technologies separately from browser prototype tests.

## Reference decisions

- **Things for Mac** informed the reduction of persistent navigation and immediate keyboard access to destinations. OutBuild uses a project bar and drives the first screen from signed handoffs and approvals. [Things Slim Mode and Quick Find](https://culturedcode.com/things/support/articles/3238254/)
- **Apple Mail** informed the separate triage and reading surfaces and the user’s control over list density. [Mail viewing preferences](https://support.apple.com/guide/mail/change-viewing-settings-cpmlprefview/mac)
- **GitHub Desktop** informed visible project context and the separation of an activity stream from reviewable evidence. [GitHub Desktop branch history](https://docs.github.com/en/desktop/making-changes-in-a-branch/viewing-the-branch-history-in-github-desktop)
- **Apple’s macOS guidance** informed native materials, keyboard behavior and the accessibility acceptance checks. [Adopting Liquid Glass](https://developer.apple.com/documentation/TechnologyOverviews/adopting-liquid-glass) · [Accessibility HIG](https://developer.apple.com/design/human-interface-guidelines/accessibility)

## Prototype boundary

This concept uses sample data and local interactions. It demonstrates the full navigation, reflow, signing context, command review, and settings architecture. Menu bar integration, notifications, signing, project persistence and CLI execution are represented through the prototype and need native implementation. The existing project settings and backend contracts are the production reference.
