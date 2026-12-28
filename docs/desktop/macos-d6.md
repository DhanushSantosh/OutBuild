# D6 · OutBuild for Mac

The [interaction plan](macos-interaction-plan.md) and D5 discussion prototype now inform the native SwiftUI workspace. The preview uses the configured OutBuild CLI. Actions can change real projects.

## Walkthrough

1. Open a project from the hub. Check the project and signing identity in the sidebar. Use the profile menu to change who acts in the app. Setting the CLI default is separate.
2. Open Inbox and choose Needs You, Unread, All or Waiting. Waiting shows open outgoing requests by recipient. Review requests belong to the named reviewer even if the owner's lease lapses.
3. Read the discussion. For an explicitly linked task, expand evidence with ⌘E or open the task. A narrow window gives evidence the full reading area. Return to the discussion to reply.
4. Review the project, sender, recipient, linked task and text before sending. A reply posts an FYI. Acknowledging, completing or rejecting a request is separate. Drafts stay in memory by project, actor and message until sent or the app quits.
5. Use Work to follow assignments and review task details. Use Documents to browse governed versions, local drafts and artifacts. Narrow windows move the browser into a popover.
6. In Agents, inspect access, follow assigned work or compose a message. Only Claude, Codex and OpenCode have bundled marks. Other participants use system symbols.
7. Follow an approval to its row and check the affected scope. Rejection requires confirmation. Elevated approval still uses the existing signing flow. Inspect Activity to trace changes back to their source.
8. Use Overview for a project summary and Project Settings for health, profiles and maintenance. App Settings controls appearance, landing section, reading size, evidence, menu bar privacy, the CLI and project upgrades. Search combines navigation, project records and commands.

## Verification and remaining work

The macOS suite passed 16 tests including a disposable CLI reply round trip. Two fixture-dependent tests skipped (Team connectivity and elevated human signing). The command catalog matches 99 CLI paths. Catalog coverage does not establish end-to-end parity.

Light and dark captures covered 11 workspace states at 920 × 600 and 1280 × 800. To reproduce, set OUTBUILD_DESKTOP_PROJECT to a disposable project, OUTBUILD_SNAPSHOT_DIR to a new output folder and OUTBUILD_SNAPSHOT_WIDTH and OUTBUILD_SNAPSHOT_HEIGHT to the desired dimensions. The offscreen renderer cannot reliably reproduce the native glass sidebar. Check it in the running app.

D7 should verify live Team and signing flows and additional evidence relationships. D8 should cover VoiceOver, keyboard traversal, reduced transparency, older macOS and performance with large projects. Release Phase 6 remains on hold.
