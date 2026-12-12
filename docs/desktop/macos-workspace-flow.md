# OutBuild for macOS

## Workspace flow

1. **Open a project.** The Projects view is the entry point for opening, creating, and switching projects. Opening a project starts read-only. Overview is the default destination and shows verification, signing state, and current work.
2. **Choose a signing profile.** Overview shows the active signer or a prompt to choose one. Switching projects opens the configured destination and clears the previous signer and search. An offline Team project keeps verified local history available while writes are disabled.
3. **Review what needs attention.** Overview shows actionable Inbox entries and open work assigned to the current actor. Open a row to go straight to its detail. Browse the full Inbox or Work queue when looking beyond those lists.
4. **Act and confirm.** Use Inbox for acknowledgements, Work for task changes, and Approvals for governed decisions. The desktop app continues to work with the same project and command transport as the CLI.

## Find and run commands

Use **⌘K** or the toolbar magnifying glass to search the current workspace and the installed CLI catalog. **⌘⇧K** opens the same search scoped to CLI commands. Select a result to review its flags, folder and signing profile, then choose **Run** or **Open in Terminal**. Selecting a command does not execute it. **⌘F** opens the **This View** scope for filtering the current list.

## Native window and app settings

The main window keeps the native sidebar and inspector. At compact widths it opens with the sidebar collapsed and keeps the section menu in the toolbar. Inbox and Documents show a single reader pane when space or text size calls for it. The inspector opens as a sheet in a compact window.

Open App Settings from the toolbar or with **⌘,**. Set theme, larger text, menu bar visibility, whether to reopen the last project, the landing section for projects, or the default search scope. CLI diagnostics live under **CLI & About**. Project settings remain in Project.

## Next design passes

| Surface | User flow | Acceptance |
| --- | --- | --- |
| Projects and onboarding | Open or create a project, find or choose a profile, and reach the first task | Users can recover from missing folders or profiles and distinguish removing a project from deleting its data |
| Inbox and approvals | Open an item, see who is asking and what needs signing, then act or defer | A successful action shows its result, and a failure leaves the user on the item with a clear recovery path |
| Work | Find a task, see who owns it and what it needs, then take, hand off, or review it | The current state, lease, and applicable actions are easy to find, and returning from detail preserves the queue |
| Documents and drafts | Read, revise, and recover an edit | Users can see what version they are editing and retain local text if saving conflicts |

Use system materials for navigation and controls, keep reading and editing surfaces quiet, and check each flow with keyboard navigation, VoiceOver, both appearances, and a narrow window. Keep advanced operations discoverable through global search.
