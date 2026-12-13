# OutBuild Workspace · Unified native prototype

A local SwiftUI review prototype for Apple silicon on macOS 26 or newer. Run ./build.sh and open the printed app path. It shares the D5 fictional requests, the existing OutBuild theme, Outward Frame mark, and built-in provider artwork. It has its own bundle identity and uses no project credentials or network services.

## Try the unified global and project flow

1. Click the top OutBuild mark in the far-left rail (or press `⌘0`) to open the **Global** level: **Needs You** (cross-project reviews, governed approvals, and missing-folder alerts), **Projects** (`Open Folder…`, `New Project…`, auto-detected moved folder `Relocate`/`Locate…`, and `Remove…`), and **Identities & CLI**.
2. Click a neutral project monogram tile (`OB`, `LS`, or any project added with `+`) to enter that project. All projects use the global Signal accent uniformly without per-project color coding.
3. Start in OutBuild → Team join recovery, begin a reply, then open Recovering Team access or Timeline. Switching projects and back preserves each project's surface, scroll position, and draft.
4. Use the sidebar footer to toggle between **You (Signing active)** and **Read-Only View**, which disables reply composers and write actions across both Global and Project views.
5. Press `⌘K` (or `⌘⇧K` for CLI Commands) to open the Global Command Palette spanning **This Project**, **All Projects**, and the **CLI Commands** catalog. Press `⌘,` for App Settings.

Hover over a rail icon to see its name. The left edge bar marks the active workspace or Global home. Use `⌘1`, `⌘2` and `⌘3` for Discussion, Evidence and Timeline, `⌘E` to jump to Notes, and `⌘[` / `⌘]` for Back/Forward navigation. Drafts, approvals, new/relocated projects, and simulated replies only persist during this session.

The build runs navigation checks before packaging. The window capture harness supports `CHECK_DRAFT=1`, `SECOND_PROJECT=1`, `GLOBAL=1` (`GLOBAL_PAGE`), `OPEN_PALETTE=1` (`PALETTE_SCOPE`), `PAGE`, `LIGHT=1`, and `WORKSPACE_WINDOW`. Production integration, full accessibility validation and changes to D6 await feedback.
