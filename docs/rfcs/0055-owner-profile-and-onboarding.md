# RFC 0055: One owner profile, Add Project and guided onboarding

## Status and owners

- Status: accepted (owner, 2026-12-30), with every removal in the redundancy audit
- Author: claude (2026-12-30)
- Builds on: RFC 0051 (agent identity isolation), RFC 0052 (join grants),
  RFC 0054 (full control in the Mac app)
- Needs an RFC because it adds CLI commands and a field in the user's stored
  configuration. The Mac screens are included so that the design is in one place.

## Problem

1. **The owner is typed again for every project.** The app suggests the Mac's
   account name, so one person ends up with different owner names. An owner's name
   is fixed when a project is created and cannot be corrected later.
2. **Creating a project is a form, not a flow.** It asks for an "Owner actor name"
   and an "Authority Mode" with database names. Opening a folder that is not set up
   ends in an error.
3. **There is no onboarding.** A new person sees an empty project list. Nothing
   explains agents, invitations, tasks or approvals, or says what to do next.
4. **Projects look alike.** Each is a two-letter tile.

## Decisions so far (owner, 2026-12-30)

1. The owner profile is a global setting, created during onboarding, and new
   projects use it by default.
2. Creating a project gets a better flow, and a project can have a photo.
3. Onboarding is persistent and guided, so a person learns how to use the app.

## Proposed design

### Owner profile

The user configuration (`config.json` beside the signing profiles) gains one
optional field:

```json
"default_owner": { "id": "alex", "display_name": "Alex Morgan" }
```

| Command | Effect |
| --- | --- |
| `outbuild profile owner show` | Shows the default owner, or that none is set. |
| `outbuild profile owner set --id <id> [--display-name <name>]` | Sets it. |
| `outbuild profile owner clear` | Removes it. |

- `init` uses `--owner` when given, then the default owner, then asks. With
  `--non-interactive` and neither, it fails as it does today.
- `init` records the display name on the owner. Today it repeats the ID.
- `set` and `clear` refuse to run in an agent's process, like `init`.
- **It is a name, not a key.** Every project still creates its own owner signing key
  and its own passphrase-protected key. One leaked key never opens another project.
- **Existing projects keep their owner.** An owner is set once and stays for the life
  of a project (`docs/governance.md`). Changing the default affects new projects.

The app shows it in Settings, on a new Owner tab, and says both of these things there.

### Add Project

One action replaces Open Folder and New Project.

1. **Choose a folder.** The app reads it.
   - Already set up: it opens.
   - Not set up: it continues to step 2. It is not added to the project list until
     it is.
   - Home folder or the whole disk: refused, with the reason.
2. **Name what is being created.** A photo, the folder's name, and "Owner: Alex"
   with a Change button. "Just on this Mac" is selected. "With a team server" opens
   the two server fields.
3. **Set a passphrase for approvals.** This is the existing step from RFC 0054. It
   can be skipped and done later.
4. **Invite the first agent,** or skip.

The command line keeps `init` as it is. Steps 1 to 4 run commands that exist today.

### Project photo

- PNG, JPEG, HEIC or any other image macOS can read, chosen from a file or dropped
  on the tile. The app crops it to a square, scales it to 512 pixels and saves a new
  PNG, so location and camera data are not kept.
- It appears in the rail, on Home, in the sidebar header and in the menu bar. Without
  one, the letters stay.
- It can be changed or removed later in Project settings.
- **Stored on this Mac**, in the app's Application Support folder under the project's
  ID. It follows a moved folder, is deleted when the project is removed, and needs no
  change to the CLI, the project's files or its signed history. Teammates and other
  Macs do not see it.

### Onboarding

Two parts, so setting up is short and learning happens in the real app.

**Setup** opens in the main window when it has never been finished:

1. **Welcome.** What OutBuild does, in three lines.
2. **Check this Mac.** Finds the command-line tool and its version.
3. **Owner profile.** Name and ID. If this Mac already has projects, it suggests the
   owner name used by most of them.
4. **First project.** The Add Project flow. Existing projects count.

**The guide** is a checklist that stays in the sidebar until it is finished or hidden.
Each item has a line of explanation and a Show Me button, which opens the right page
and points at the actual control.

| Item | Ticked when |
| --- | --- |
| Set a passphrase for approvals | the owner has an elevated key |
| Invite an agent | an invitation or another agent exists |
| See the agent join | an agent is active |
| Create a task | a task exists |
| Read and answer a message | the owner has sent or acknowledged one |
| Decide an approval | an approval was approved or rejected |
| Check the signed history | the person opens Audit & health |

- **It is persistent.** Setup reopens at the step where it stopped, after a quit or a
  crash. The guide is kept per project.
- **It reads real state.** Items tick themselves whichever way they were done, so an
  existing project starts mostly complete. Only the last item depends on a visit.
- **It never blocks.** Setup can be skipped, and Help → OutBuild Guide brings both
  parts back.
- **It never acts for the person.** Show Me points at a control and does not press it.
  It signs nothing.
- It works with VoiceOver and the keyboard, and respects Reduce Motion.

## Alternatives considered

- **Keep the default owner only in the app.** Simpler, with no CLI change, but
  `outbuild init` in a terminal would still ask, and the two would disagree.
- **One owner key for every project.** It would mean one passphrase, but one leaked
  key would then open every project. RFC 0051 separates identities on purpose.
- **Store the photo in the repository.** Teammates would see it, but the app would be
  adding a file to the person's code, and `.outbuild` itself is ignored by Git.
- **Store the photo in signed history.** It would sync in Team projects, but it adds
  an event type and permanent image data to an audit log.
- **A slideshow tour.** People click past it, and it cannot be resumed usefully.
- **A sample project.** It would show a full Inbox at once, but it needs fake agents
  with real keys, and someone has to clean it up.

## Compatibility and rollout

- The new field is optional. An older CLI ignores it, but drops it the next time it
  rewrites the file. The app then offers to set it again.
- With an older CLI, the app passes `--owner` as it does now and hides the Owner tab.
- `init --non-interactive` without `--owner` starts to work once a default is set. It
  is an error today.
- **The app cannot install a missing CLI.** Published releases have no binaries yet.
  Until Phase 6 changes that, Check This Mac links to the install guide.

Order, each step usable on its own:

1. Default owner in the CLI, and the Owner tab.
2. Add Project and project photos.
3. Removals from [the redundancy audit](../desktop/macos-redundancy-audit.md), because
   the guide points at controls that would otherwise move.
4. Setup and the guide.

## Security and privacy

- The default owner holds a name and an ID, no key. An agent running as the same user
  could edit the file, as it can edit the signing profiles today. It would change the
  suggested name for a future project and give no access.
- The owner's name is shown before a project is created, so a changed default is
  visible.
- Photos stay on the Mac and are never sent to an authority or an agent.
- The guide contains no secrets. Invitation lines are still shown once, in the
  invitation sheet.

## Test and rollout plan

- **Go:** precedence of flag, default and prompt; refusal in an agent process; display
  name on the owner; `clear`.
- **Swift:** folder outcomes (set up, not set up, refused, missing); photo conversion,
  metadata removal, relocation and deletion; every guide item from a state fixture;
  resuming setup at each step; an older CLI.
- **By hand:** a clean macOS account, light and dark, the narrowest window, VoiceOver.

## Resolved questions

The owner accepted this design on 30 December 2026. Photos stay on the Mac, and every
removal in the redundancy audit goes ahead.
