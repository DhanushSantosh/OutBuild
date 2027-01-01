# OutBuild for macOS

## Workspace flow

1. **Set up once.** The first launch checks the command-line tool and saves an owner profile, which new projects use. It resumes where it stopped, and **Help › Set Up OutBuild…** reopens it ([RFC 0055](../rfcs/0055-owner-profile-and-onboarding.md)).
2. **Open a project.** Home is the entry point for adding and switching projects. **Add Project…** (⌘O) opens a folder, or sets it up if it is new. Each project restores its own navigation history, and its **Get Started** guide stays in the sidebar until its steps are done or it is closed.
3. **Check the owner.** The app automatically uses the project owner. Agent identities remain visible in Team for administration. Offline Team projects retain verified history with writes disabled.
4. **Review what needs attention.** Overview shows actionable Inbox entries and open work assigned to the current actor. Open a row to go straight to its detail. Browse the full Inbox or Work queue when looking beyond those lists.
5. **Act and confirm.** Use Inbox for acknowledgements, Work for task changes, and Approvals for governed decisions. The desktop app continues to work with the same project and command transport as the CLI.

The sidebar, the Workspace menu and the toolbar's section menu list the same eight pages: Overview, Inbox, Approvals, Tasks, Documents, Agents, Activity and Project settings. The other pages, such as Drafts, Providers or Audit & health, are tabs of these and can be found with ⌘K.

## OutBuild Agent

OutBuild Agent sits outside the projects, at the top of the rail. **⇧⌘A**, Home, the menu bar and ⌘K open it too, with or without a project open. It is a chat that reads your projects, explains them and proposes changes ([RFC 0056](../rfcs/0056-outbuild-agent.md)). It runs the Codex installed on the Mac, after a separate ChatGPT sign-in. A change appears as a card in the reply, with what it does, who signs it, and **Allow** and **Decline**. Several changes arrive as one plan. Changes that need the app's own window, such as an invitation or an approval, open it filled in. A chat that waits for an answer has a question mark in the list. A new chat covers all your projects; the menu in the message box narrows it to one. **Projects it works in**, under the chats, keeps it out of a project altogether, as does **Project settings › OutBuild Agent**. Team projects start off. **⌘N** starts a new chat here, and **⌘\** hides the chats.

## Search

Use **⌘K** or the toolbar magnifying glass to search the open project and the app's own actions. CLI commands do not appear in the app ([RFC 0054](../rfcs/0054-mac-app-full-control.md)). **⌘F** opens the **This View** scope for filtering the current list.

## Next design passes

| Surface | User flow | Acceptance |
| --- | --- | --- |
| Projects and onboarding | Open or create a project, confirm the owner, and reach the first task | Users can recover from missing folders or profiles and distinguish removing a project from deleting its data |
| Inbox and approvals | Open an item, see who is asking and what needs signing, then act or defer | A successful action shows its result, and a failure leaves the user on the item with a clear recovery path |
| Work | Find a task, see who owns it and what it needs, then take, hand off, or review it | The current state, lease, and applicable actions are easy to find, and returning from detail preserves the queue |
| Documents and drafts | Read, revise, and recover an edit | Users can see what version they are editing and retain local text if saving conflicts |

Use system materials for navigation and controls, keep reading and editing surfaces quiet, and check each flow with keyboard navigation, VoiceOver, both appearances, and a narrow window. Keep advanced operations discoverable through global search.
