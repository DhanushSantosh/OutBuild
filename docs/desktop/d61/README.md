# D6.1 · OutBuild Spaces

Three native SwiftUI navigation studies share four fictional reviews across two projects. D6 remains at db05349. Build with ./build.sh on Apple silicon with macOS 26 or later and the matching developer tools. Open the printed app path.

## Architecture

All Projects → project → review → discussion, evidence, task or agent. The toolbar names the active project. The folder menu resumes a project at the last visited review and page during this session. Back and Forward traverse actual visits, including cross-project jumps. The design switch preserves the active object. Drafts and simulated replies are per review, in memory only.

| Study | Persistent context | How to test | Trade-off |
| --- | --- | --- | --- |
| Library (⌘1) | Project tree and related items | Start a reply, inspect the report, switch projects and return | Clear orientation costs horizontal space |
| Notebook (⌘2) | Document with discussion in the margin | Read the notes, focus the page and restore discussion | Works best when a document exists. A standalone request needs a discussion fallback |
| Timeline (⌘3) | Events for one review | Follow the agent, task, revision and review request | Reveals the sequence but makes switching projects less immediate |

Try ⌘K to find a sample item, ⌘E to inspect evidence and ⌘[ or ⌘] to retrace your steps. Sending requires confirmation and only appends a sample reply. All sample activity disappears on quit.

## Integration boundary

D6 keeps the full command catalog. In a future implementation project reads belong to the current workspace, mutations require a visible signer and scope, privileged actions retain the signing flow, streams feed Activity and external launches remain explicit. These studies do not connect to projects or execute commands.

The build checks project resume, history traversal and forward-history invalidation. Visual checks cover light and dark windows at desktop and compact widths. Full accessibility and live data validation remain open. No production direction has been selected.
