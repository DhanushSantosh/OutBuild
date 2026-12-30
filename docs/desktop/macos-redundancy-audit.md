# Mac app redundancy audit

Read from the source of `apps/desktop/macos` at `3fae013` on 30 December 2026 by
claude. The owner approved every removal on the same day.

## A. Same thing in several places

| # | What repeats | Where | Recommendation |
| --- | --- | --- | --- |
| A1 | **Sidebar pages that are tabs of another page.** 9 of the 17 sidebar entries open a tab that is also on the page itself. | My work, Blockers and Archive search are Tasks filters. Contracts & decisions, Artifacts and Drafts are Documents tabs. Providers and Skills are Agents tabs. Audit & health is a Project settings tab. | Keep the tabs and list 8 destinations in the sidebar: Overview, Inbox, Approvals, Tasks, Documents, Agents, Activity, Project settings. Show the blocked count beside Tasks. |
| A2 | **Adding a project.** Two separate flows with four names: Open Folder, New Project, Initialize New Project and Initialize OutBuild Project. | Home, the rail's + menu, the File menu, the menu bar and the sheet title | One **Add Project…** action (RFC 0055) that opens the folder or sets it up. |
| A3 | **The page's create button.** The toolbar's + already does it on every page. | Request Approval appears three times on an empty Approvals page. Invite Agent, Add Provider, New Document and Run Doctor appear twice. | Keep the toolbar button, and the one in an empty page. Remove the ones in the filter bar. |
| A4 | **Verify signed history** | Twice on Activity (toolbar and filter bar), the Workspace menu, and Audit & health | Keep Audit & health and the menu. Activity shows the result only. |
| A5 | **Integrity, event count and connection** | Sidebar subtitle, Overview header, two cards in Project settings, the Details panel, Home rows and the menu bar | Keep the sidebar subtitle and Audit & health. Show it elsewhere only when something is wrong. |
| A6 | **Who the owner is** | Rail button, Home's bottom bar, Overview header, an Identity card in Project settings, and the Details panel | Keep the rail button. The owner profile itself moves to the app's Settings (RFC 0055). |
| A7 | **"Workspace" card in Project settings** | Three links: Agents, Approvals and App Settings | Remove. All three are always one click away in the sidebar and rail. |
| A8 | **Needs Attention** | Home, Overview, Inbox's Needs You filter and the menu bar. Approvals are also in Inbox. | Remove it from Home, where it only covers the project that is already open. |
| A9 | **Take, Claim… and Start on a task.** Take is claim plus start. | Task page and the right-click menu | Keep Take, with an option for how long to hold it. Show Start only on a task already claimed. |
| A10 | **Register… and Invite Agent…** Both add an agent. | Agents | Make Invite Agent the main action. Move registration, for people and manual activation, into a menu. |
| A11 | **Shortcuts tab in Settings** | Repeats the menus, and lists only some shortcuts | Remove it once the guide exists. The menus already show each shortcut. |

## B. Repeated code

| # | What | Recommendation |
| --- | --- | --- |
| B1 | The "Remove project" alert is written twice, in `DesktopApp.swift` and `ProjectsHubView.swift`, and the two texts differ for a missing folder. | One shared modifier. |
| B2 | The project options menu is written twice: the rail's right-click menu and the Home row's menu. | One shared menu. |
| B3 | The error strip is written twice: Home and the project page. | One shared view. |
| B4 | The per-page create action is one `switch` for the label and another for the behaviour. | One table on `ProjectPage`. |

## C. Unused code

Nothing in the app or its tests reads any of these.

- `Views/WelcomeView.swift`: the whole file. Home has its own welcome layout.
- `Workspace.swift`: `filterHistory`, `lastReceipt` (set, never shown), and
  `rememberedProfiles` (cleaned up in three places, never written).
- `Backend/OutBuildModels.swift`: `DeliveryEvidence`, `InteractiveSessionState`,
  `VersionInfo`, `asLocalProfile`, `authorityHost`, `intValue`, `offerList`, and
  `isDefaultActive` (set, never read).

## D. Faults found on the way

- **The Details panel shows the wrong item.** On Contracts & decisions, Artifacts,
  Drafts, Providers and Skills it describes a document or agent that is not the one
  on screen. With nothing selected, other pages show the first item in the list.
- **Opening an ordinary folder looks like a failure.** The app says it is not an
  OutBuild project, offers only Retry and All Projects, and keeps the folder in the
  project list.
- **New projects suggest the Mac's account name as the owner.** That is how one
  person ends up as differently spelled owners in different projects.

## Suggested order

Do A1 to A8 before the onboarding guide, because the guide points at these
controls. B, C and D can go in the same change. A9 to A11 can follow.
