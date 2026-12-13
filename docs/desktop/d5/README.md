# Mac D4–D5 · Discussion and evidence

The owner selected Discussion with Inbox triage and expanded Evidence. This [D3](../d3/README.md) follow-up is an isolated SwiftUI review prototype. It uses four fictional examples, no project connection and no persistent data.

## D4 · Shared design rules

- Keep the project mark, destinations and request list in one native sidebar. “Needs You” holds unanswered requests. “Waiting” holds simulated replies without changing task completion. Show state in words as well as color.
- Use system text for the discussion, 15 pt messages with 4 pt leading, 32 pt author symbols and 24 pt between entries. Group title, owner and reviewer together. Keep prose within 660 pt. Use 16 pt serif evidence text at rest and 18 pt when expanded.
- Use the existing Outward Frame and dynamic Signal accent. Reserve glass for the system navigation, toolbar and send control. Keep the composer outside the scrolling transcript. No custom motion. Let native focus and appearance follow the system.
- With 795 pt or more of detail space, show notes alongside the exchange. Expand the notes to place a short request and composer alongside the reading surface. Below that threshold use one surface, a document link and an explicit return action. Keep the same draft per request throughout.
- Never send on navigation. Show the sender, recipient, project and full text for confirmation. Block submission offline and retain the draft in memory. The integrated design must use authoritative attention and signing rules before any real write.

## D5 · Try the review

On Apple silicon with macOS 26+ and matching developer tools, run `./build.sh` and open the printed app path. It builds the session checks and a locally signed sample app.

1. Open Team join recovery. Type a request, select another row and return. The draft should still be present.
2. Use ⌘E to read the notes. Narrow the window and return to the discussion. Use ⌘K to find a sample report.
3. In the ellipsis menu simulate offline. Try editing, then reconnect. Press ⌘Return to review the message. Keep editing or simulate sending. Find the conversation under Waiting.
4. Reset the sample session from the menu. All simulated replies and drafts are cleared.

[Discussion](discussion.png) · [Compact](compact.png) · [Evidence](evidence.png). Offscreen captures have an opaque sidebar and omit live glass compositing.

This checkpoint covers the review workflow. Work, Documents and Agents are links into the samples. The full catalog, real identities, persistent history, settings and other production surfaces remain for later stages. Live accessibility and full keyboard validation remain open. Await owner feedback before D6.

### Provider identity

The request list, exchange, search, library, evidence attribution and send confirmation pair provider artwork with readable names. Claude and OpenAI (Codex) use the existing landing assets. The monochrome OpenAI mark follows system foreground color. Antigravity uses the local app icon with the installed IDE artwork as a fallback. Unknown providers use a neutral symbol. Sample names identify providers only in this prototype. Production should use registered provider IDs.
