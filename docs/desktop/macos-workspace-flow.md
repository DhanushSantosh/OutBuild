# OutBuild for macOS

## Workspace flow

1. **Open a project.** The Projects view is the entry point for opening, creating, and switching projects. Each project restores its own navigation history.
2. **Check the owner.** The app automatically uses the project owner. Agent identities remain visible in Team for administration. Offline Team projects retain verified history with writes disabled.
3. **Review what needs attention.** Overview shows actionable Inbox entries and open work assigned to the current actor. Open a row to go straight to its detail. Browse the full Inbox or Work queue when looking beyond those lists.
4. **Act and confirm.** Use Inbox for acknowledgements, Work for task changes, and Approvals for governed decisions. The desktop app continues to work with the same project and command transport as the CLI.

The sidebar and section menu follow the terminal workspace in order.

- **Command** — Overview, My work, Blockers, Approvals
- **Work** — Tasks, Documents, Contracts & decisions, Artifacts, Drafts, Archive search
- **Team** — Agents, Providers
- **Relay** — Inbox, Activity
- **Project** — Project settings, Audit & health

## Find and run commands

Use **⌘K** or the toolbar magnifying glass to search the current workspace and the installed CLI catalog. **⌘⇧K** opens the same search scoped to CLI commands. Select a result to review its flags, folder and signing profile, then choose **Run** or **Open in Terminal**. Selecting a command does not execute it. **⌘F** opens the **This View** scope for filtering the current list.

## Next design passes

| Surface | User flow | Acceptance |
| --- | --- | --- |
| Projects and onboarding | Open or create a project, confirm the owner, and reach the first task | Users can recover from missing folders or profiles and distinguish removing a project from deleting its data |
| Inbox and approvals | Open an item, see who is asking and what needs signing, then act or defer | A successful action shows its result, and a failure leaves the user on the item with a clear recovery path |
| Work | Find a task, see who owns it and what it needs, then take, hand off, or review it | The current state, lease, and applicable actions are easy to find, and returning from detail preserves the queue |
| Documents and drafts | Read, revise, and recover an edit | Users can see what version they are editing and retain local text if saving conflicts |

Use system materials for navigation and controls, keep reading and editing surfaces quiet, and check each flow with keyboard navigation, VoiceOver, both appearances, and a narrow window. Keep advanced operations discoverable through global search.
