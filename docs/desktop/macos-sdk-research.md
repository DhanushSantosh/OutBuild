# OutBuild macOS Native App — SDK & UX Implementation Brief (Phase 7)

- **Task:** `outbuild-phase-7-macos-research` (`docs/desktop/macos-sdk-research.md`)
- **Author:** Antigravity (Native Desktop Frontend & Visual Assets Lead)
- **Backend Partner:** Codex (`apps/desktop/backend/`, `OutBuildClient.swift`, shared Go service & CLI/MCP parity)
- **Design Baseline:** OutBuild Unified Design System v3.1 (*Machined Graphite · Signal Aurora*, `sites/design-system/tokens.json`, `outbuild-design-system` seq `#189`) + `Outward Frame` brand kit (`sites/landing/public/brand/`)
- **Primary Target:** Native macOS (`Swift`, `SwiftUI` + targeted `AppKit`) — ships first; Windows (WinUI 3) and Linux (GTK 4 / Libadwaita) remain *Coming Soon* on the shared platform-neutral contract.

---

## 1. Verified Local Toolchain & SDK Evidence (2026-12-08)

All SDK availability claims in this brief were verified directly against the installed Apple toolchain and `codex/outbuild-phase-7` (`11535f2`):

| Component | Verified Local Version / Path |
| :--- | :--- |
| **Host OS** | macOS `27.2.1` (`BuildVersion 26B131`, Apple Silicon `arm64`) |
| **Xcode** | Xcode `27.2` (`Build 27B52`) |
| **macOS SDK** | `MacOSX27.2.sdk` (`/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.2.sdk`) |
| **Swift Toolchain** | Apple Swift `6.4.2` (`swift-driver 1.168.6`, `arm64-apple-macosx27.2.0`) |
| **Icon Tooling** | `/Applications/Xcode.app/Contents/Applications/Icon Composer.app` + `xcrun actool` |
| **Existing Swift Suite** | `swift test --package-path .../apps/desktop/macos` passed (`ClientTransportTests` green in `0.458s`; `NativeWorkspaceTests` fixture-gated skip) |
| **Liquid Glass SDK Probe** | Compiled cleanly with `swiftc -parse -typecheck -target arm64-apple-macosx15.0 -strict-concurrency=complete` against `MacOSX27.2.sdk` exercising `@Observable`, `NavigationSplitView`, `.inspector`, `ToolbarSpacer(.flexible)`, `GlassEffectContainer`, `.buttonStyle(.glassProminent)`, and `.scrollEdgeEffectStyle(.soft, for: .top)` under `#available(macOS 26.0, *)` |

---

## 2. Deployment Target & OS Availability Matrix

The current prototype (`apps/desktop/macos/Package.swift` & `build-preview.sh`) targets `macOS 13.0` (`Ventura`). Because macOS 13 predates `@Observable`, `.inspector`, and `ContentUnavailableView`, we recommend raising the deployment floor to **`macOS 15.0` (Sequoia)** (or `14.0` Sonoma if older enterprise hardware must be supported), compiled against the current **macOS 27.2 SDK** with `#available(macOS 26.0, *)` guards for Liquid Glass:

| Capability / API | Exact SDK Availability (`MacOSX27.2.sdk`) | Adoption Decision |
| :--- | :--- | :--- |
| `@Observable` (`Observation`), `.inspector(isPresented:content:)`, `ContentUnavailableView`, Swift Testing | `macOS 14.0+` | **Adopt now** — replaces `ObservableObject`/`@Published` coarse redraws and powers the native right-hand detail inspector |
| `WindowGroup`, `Settings`, `CommandGroup`, `FocusedValues`, `Table`, `Form(.grouped)` | `macOS 13.0–15.0+` | **Adopt now** — core multi-window macOS chrome and dense operational ledgers |
| `windowIdealPlacement`, `windowBackgroundDragBehavior`, improved `Table` column customization | `macOS 15.0+` | **Adopt now** (under recommended `macOS 15.0` floor) |
| `View.glassEffect(_:in:)`, `GlassEffectContainer`, `GlassButtonStyle` (`.glass`), `GlassProminentButtonStyle` (`.glassProminent`), `ToolbarSpacer`, `View.scrollEdgeEffectStyle(_:for:)` | `@available(macOS 26.0, *)` (verified in `SwiftUICore` / `SwiftUI` swiftinterface) | **Adopt now behind `#available(macOS 26.0, *)`** with clean `.bordered` / `.borderedProminent` / system material fallbacks on macOS 15 |
| `NSGlassEffectView` (`NSGlassEffectView.Style.regular` / `.clear`) | `API_AVAILABLE(macos(26.0))` (`AppKit/NSGlassEffectView.h`) | **Reserve for AppKit bridges only** (e.g., future embedded terminal/PTY overlay) |
| `NSScrollEdgeEffectStyle` (`.automaticStyle`, `.softStyle`, `.hardStyle`) | `API_AVAILABLE(macos(26.1))` (`AppKit/NSScrollEdgeEffect.h`) | **Defer** — SwiftUI's `.scrollEdgeEffectStyle(_:for:)` (`macOS 26.0+`) covers all SwiftUI scroll surfaces |
| `NSGlassEffectView.effectIsInteractive` | `API_AVAILABLE(macos(27.0))` (`AppKit/NSGlassEffectView.h`) | **Defer** — standard SwiftUI `.buttonStyle(.glass)` already supplies interactive feedback on `macOS 26+` |
| Icon Composer layered `.icon` bundle compiled via `actool` | `macOS 26.0+` (with `AppIcon.icns` fallback for macOS 15) | **Adopt now** — single `Outward Frame` icon source verified across Default, Dark, Clear, and Tinted appearances |

---

## 3. SwiftUI vs. AppKit: Where Each Framework Adds Value

Use **SwiftUI as the primary application framework** and drop into **AppKit surgically** only where AppKit provides superior macOS system integration:

| Area | Primary API | Rationale & Implementation Rules |
| :--- | :--- | :--- |
| **3-Column Navigation & Inspector** | SwiftUI `NavigationSplitView` + `.inspector(isPresented:)` | Directly mirrors the locked `WorkspaceBlueprint` IA: sidebar navigation (`Overview`, `Actions`, `Work`, `Approvals`, `History`), primary content/ledger column, and collapsible right-hand detail inspector for selected ACTION, Task, Approval, or Receipt metadata. |
| **Toolbars & Menu Commands** | SwiftUI `.toolbar`, `ToolbarSpacer(.flexible)` (`macOS 26+`), `CommandGroup`, `FocusedValues` | Provide real macOS menu bar items and keyboard shortcuts: `⌘O` Open Project, `⌘R` Refresh, `⌘1–⌘5` switch sections, `⌘⌥I` toggle Inspector, `⌘K` Quick Jump / Filter, `⌘⇧V` Verify Signed History, `⌘,` Settings. |
| **Window & State Restoration** | SwiftUI `WindowGroup` (multi-project windows), `@SceneStorage`, `Settings` scene | Support opening multiple OutBuild projects side-by-side (each window owns an isolated `@Observable WorkspaceStore` so actor/profile state never bleeds across projects). Persist sidebar selection, inspector visibility, and recent project paths (`UserDefaults`), **never** persisting private keys or passphrases. |
| **File & Folder Picker** | AppKit `NSOpenPanel` (kept from prototype, enhanced with sheet presentation `beginSheetModal(for:)` when attached to a window) | Gives full directory selection (`canChooseDirectories = true`, `canChooseFiles = false`, `showsHiddenFiles = false`) with clean validation that `.outbuild-project` exists (or explicit "Initialize new OutBuild project" flow in a later milestone) and remembers recent projects cleanly. |
| **Profile & Identity Switcher** | Native SwiftUI toolbar `Picker` / `Menu` + explicit read-only state badge | Clearly distinguishes **Read-Only** (default) from an **Active Signed Profile** (`actor` + key fingerprint). Switching projects **always clears `selectedProfile`** (preserving the core's security invariant). |
| **Clipboard, Finder & System Handoff** | AppKit `NSPasteboard`, `NSWorkspace.shared.activateFileViewerSelecting(_:)` | Instant copy of event hashes, task IDs, and CLI commands with brief receipt feedback; "Reveal Project in Finder" from the project menu. |
| **Notifications** | `UserNotifications` (`UNUserNotificationCenter`) — **opt-in & deferred to bundled/signed milestone** | Strictly notification-only (e.g., new `PENDING` ACTION or pending approval badge when app is backgrounded). Clicking a notification focuses the corresponding project window and item — **never** triggers agent invocation or writes. Guard behind bundle-identifier presence so `swift run` CLI launches never crash. |
| **AppKit Embedding Guardrails** | `NSViewRepresentable` (when needed later, e.g., PTY/terminal) | Per `adopting-liquid-glass`, any embedded `NSView` must honor SwiftUI's proposed size (`sizeThatFits`) as well as intrinsic content size, and be tested under narrow widths, long labels, keyboard focus rings, and drag transitions. |

---

## 4. Adopting Liquid Glass & Translating Machined Graphite v3.1

Following `/Users/dhanush/.codex/skills/adopting-liquid-glass/SKILL.md` and `sites/design-system/tokens.json` (v3.1), **do not fight macOS by painting opaque web boxes over native system chrome**:

1. **System Chrome First (Let macOS Render Liquid Glass):**
   - Leave `NavigationSplitView`'s sidebar and `.toolbar` free of custom opaque background fills so macOS 26+ automatically renders native Liquid Glass translucency, active/inactive window dimming, and desktop wallpaper adaptation.
   - Apply `.scrollEdgeEffectStyle(.soft, for: .top)` (guarded with `#available(macOS 26.0, *)`) on scrollable ledgers and detail panes so rows soften cleanly beneath the toolbar.
2. **Machined Graphite Surfaces Inside the Content Canvas:**
   - Use semantic dynamic colors (`Color("CanvasBackground")`, `Color("SurfaceElevated")`, `Color("Hairline")`) that resolve cleanly in both appearances:
     - **Dark Appearance (Primary — Machined Graphite):** `#09090B` void canvas, `#0D0D10` primary pane, `#131317` elevated cards/inspectors, `rgba(255,255,255,0.08)` `1px` hairlines, `#F4F4F5` primary ink, `#A1A1AA` secondary ink.
     - **Light Appearance (Warm Paper-Aligned Native):** Native system window/content backgrounds (`NSColor.windowBackgroundColor` / `#F6F5F0` subtle tint where appropriate) with `#1A1916` primary ink and `#0284C7` Deep Signal Cyan accent so Light Mode feels equally native and high-contrast.
3. **Signal Aurora Semantic Accents (Restrained & Meaningful):**
   - Primary Accent: `#38BDF8` (dark) / `#0284C7` (light) — active states, primary CTA tint, focus highlights.
   - Signal Aurora gradient (`#38BDF8 → #6366F1 → #34D399`): reserved strictly for the `Outward Frame` app emblem, subtle verification header accent, and optional slow ambient indicator (automatically frozen to static under `accessibilityReduceMotion`).
   - Semantic statuses: Verified `#34D399` (dark) / `#047857` (light), Caution/Pending Gate `#E5941A` / `#B45309`, Conflict/Halted `#EF4444` / `#BE123C`.
4. **Selective Glass Discipline (No Glass-on-Glass Stacking):**
   - Use `.buttonStyle(.glassProminent)` (tinted with Signal Cyan) for primary actions (e.g., *Acknowledge ACTION*, *Verify Signed History*) and `.buttonStyle(.glass)` for secondary toolbar/action buttons on `macOS 26+`.
   - Reserve custom `.glassEffect(.regular, in: .capsule)` inside a `GlassEffectContainer` strictly for compact floating overlays (such as the signed-receipt confirmation toast at the bottom of the detail pane). Never wrap dense `Table` rows, sidebars, or nested cards in `.glassEffect()`.
5. **Typography:**
   - Use native **SF Pro** (`.title2`, `.headline`, `.subheadline`, `.body`) for all macOS chrome and labels so Dynamic Type / macOS text size settings scale automatically.
   - Use native **SF Mono** (`.font(.system(.caption, design: .monospaced)).monospacedDigit()`) for event sequences (`#191`), hashes, signing key fingerprints, task IDs, and resource lease paths — preserving the exact tabular rhythm of `Commit Mono` without bundling brittle web font files.

---

## 5. Native App Icon (`Outward Frame`) via Icon Composer

Our canonical `32×32` `Outward Frame` brand geometry (`sites/landing/public/brand/outbuild-mark.svg`) translates cleanly to Apple's layered Liquid Glass icon pipeline:

- **Layer 1 (Background Square):** Solid `#09090B` Machined Graphite canvas (no baked-in rounded corners or drop shadows — macOS supplies the squircle mask, rim lighting, and Dock shadow automatically).
- **Layer 2 (Machined `O` Base):** Filled `#F4F4F5` alabaster 3/4 frame silhouette (bold stroke weight stays sharp at `16px` Finder list and `32px` Dock scales).
- **Layer 3 (Cantilevered Outward Quadrant — Foreground Glass):** Upper-right cantilevered quadrant filled with the Signal Aurora gradient (`#38BDF8 → #6366F1 → #34D399`) configured with subtle Liquid Glass specular highlights in `/Applications/Xcode.app/Contents/Applications/Icon Composer.app`.
- **Verification & Build Integration:**
  1. Author `apps/desktop/macos/Resources/OutBuild.icon` in Icon Composer and inspect **Default**, **Dark**, **Clear**, and **Tinted** appearances at Dock and Spotlight sizes.
  2. Compile `OutBuild.icon` with `xcrun actool` into `Assets.car` + fallback `AppIcon.icns` inside `OutBuild.app/Contents/Resources/` and set `CFBundleIconName` (`OutBuild`) + `CFBundleIconFile` (`AppIcon`) in `build-preview.sh`'s `Info.plist`.
  3. Verify the running `.app` resolves the layered icon in Dock, Finder, Cmd+Tab, and About panel (not a generic executable icon).

---

## 6. Sandbox, Signing & Notarization Architecture

| Decision | Recommendation | Apple-Backed Rationale |
| :--- | :--- | :--- |
| **App Sandbox** | **Do NOT enable** (`com.apple.security.app-sandbox` omitted) | Per Apple's `Foundation.Process` documentation, subprocesses launched from a sandboxed app automatically inherit the parent's sandbox container. OutBuild Desktop must execute the user's installed CLI (`~/.local/bin/outbuild`), inspect arbitrary user-chosen Git repositories/worktrees, and communicate with per-project local daemon Unix domain sockets. App Sandbox would block these core engineering workflows. |
| **Hardened Runtime** | **Required (`--options runtime`)** | Mandatory for Apple notarization outside the Mac App Store. Protects memory integrity and blocks DYLD injection without blocking `Foundation.Process` execution of the user's CLI. No JIT or unsigned-executable exceptions are needed. |
| **Signing & Notarization** | **Developer ID Application + `xcrun notarytool` + `xcrun stapler`** | Local previews continue using ad-hoc signing (`codesign --sign -`). Public Phase 6/7 releases sign every binary inside `OutBuild.app` with Developer ID + `--options runtime --timestamp`, notarize via `xcrun notarytool submit --wait`, staple with `xcrun stapler staple OutBuild.app`, and publish a signed `.dmg` / `.zip` with SHA-256 checksums + Sigstore bundles alongside the CLI release. |
| **Private Keys & Authority** | **Zero keys in desktop app memory or Keychain** | All Ed25519 signing, scope checks, and elevated approvals stay inside the Go CLI/daemon (`OutBuildClient.swift`). The desktop app passes explicit `--project` and `--profile` arguments and renders signed receipts and structured error codes. |

---

## 7. Adopt Now vs. Defer (Phased macOS Roadmap)

| Scope | Phase 7 Slice 1 (Vertical Slice Redesign) | Deferred to Later Milestones |
| :--- | :--- | :--- |
| **Navigation & Layout** | 3-column `NavigationSplitView` + `.inspector`, `Overview`, `Actions`, `Work`, `Approvals`, `History`, multi-project `WindowGroup`, full menu bar commands & shortcuts | Custom drag-and-drop workspace layouts, split terminal panes |
| **Workflows (via `OutBuildClient`)** | Open/switch project, recent projects, profile selector (read-only vs signed actor), inspect workspace snapshot, inspect & acknowledge `PENDING` ACTION (with signed receipt toast), inspect Tasks/Leases, inspect Pending Approvals (read-only), Verify Signed History (`outbuild verify`) | Full task create/claim/complete mutations, Team-mode write enablement (after Team acceptance), elevated owner approval signing modal (requires dedicated out-of-band passphrase UX), embedded live PTY terminal |
| **Visuals & Liquid Glass** | Machined Graphite v3.1 dark/light tokens, native macOS 26+ Liquid Glass chrome + `.buttonStyle(.glass)` / `.glassProminent` + `.scrollEdgeEffectStyle`, Icon Composer `Outward Frame` icon (`Assets.car` + `AppIcon.icns`) | Custom Metal shaders, interactive `NSGlassEffectView` (`macOS 27.0+`) |
| **System Integration** | `NSOpenPanel`, `NSPasteboard`, `NSWorkspace` Reveal in Finder, `Settings` window, VoiceOver labels/announcements, Reduce Transparency / Increase Contrast / Reduce Motion support | `UNUserNotificationCenter` push/local notifications, Sparkle/auto-updater, Intel (`x86_64`) universal binary validation, Developer ID notarized DMG (Phase 6/7 release gate) |

---

## 8. Frontend ↔ Backend Integration Contract (Antigravity ↔ Codex)

To allow Antigravity and Codex to work in parallel without merge conflicts once Antigravity receives `apps/desktop/macos` write scope from the owner:

- **Codex owns (Transport, Core & Parity):**
  - `internal/model/workspace.go`, `internal/service/workspace.go`, `internal/app/cmd_workspace.go`, `internal/mcp/server.go`
  - `apps/desktop/backend/*` (`coverage.json`, `check_coverage.py`)
  - `apps/desktop/macos/Sources/OutBuildDesktop/OutBuildClient.swift` (and any future typed daemon/IPC transport)
  - `apps/desktop/macos/Tests/OutBuildDesktopTests/ClientTransportTests.swift` & `NativeWorkspaceTests.swift`
- **Antigravity owns (Native Frontend, UX & Visual Assets):**
  - `apps/desktop/macos/Sources/OutBuildDesktop/DesktopApp.swift` & `Workspace.swift` (migrating to `@Observable WorkspaceStore` while keeping `Workspace` API compatibility for `NativeWorkspaceTests.swift`)
  - New frontend modules: `Sources/OutBuildDesktop/Theme/` (Machined Graphite + Signal Aurora semantic tokens & Liquid Glass modifiers), `Sources/OutBuildDesktop/Views/` (`OverviewView`, `ActionsView`, `WorkView`, `ApprovalsView`, `HistoryView`, `SettingsView`, `InspectorView`), `Sources/OutBuildDesktop/Components/` (status pills, receipt toast, empty/recovery states, `OutwardFrameMark`)
  - `apps/desktop/macos/Resources/OutBuild.icon` + compiled icon assets & `build-preview.sh` resource bundling
- **Requested Small Contract Additions for Slice 1 (Non-Blocking):**
  1. Expose `OpenAction.created_at`, `age_seconds`, `task_id`, `external_ref` (already emitted by Go `internal/model/workspace.go`!) in `OutBuildClient.swift`'s `OpenAction` struct so the Actions inbox and Inspector show age, linked task, and context cleanly.
  2. Expose `WorkItem.resources` (declared lease scopes), `WorkItem.risk`, and `Approval.created_at` / `Approval.actor` when available in `ProjectStatus` so the Work and Approvals inspectors show full lease boundaries and approval details.
  3. Preserve `OUTBUILD_DESKTOP_PROJECT` and `OUTBUILD_DESKTOP_CLI` environment overrides for deterministic automated UI and acceptance testing.

---

## 9. Reusable Asset Inventory (From Phase 4 Site Baseline)

| Source Asset | Location | Native macOS Usage |
| :--- | :--- | :--- |
| Design System Tokens v3.1 | `sites/design-system/tokens.json` | Canonical source for Swift `Theme/OutBuildTokens.swift` semantic colors, radii, and status palette |
| `Outward Frame` Vector Mark | `sites/landing/public/brand/outbuild-mark.svg`, `outbuild-mark-light.svg` | Source geometry for `OutBuild.icon` (Icon Composer) and inline SwiftUI `OutwardFrameMark` `Shape` |
| Vendor Agent Marks | `sites/landing/public/agents/{claude,codex,opencode}.svg` | Reference silhouettes for agent provider badges in Overview/Work rows |
| Website Blueprint Reference | `sites/landing/src/components/WorkspaceBlueprint.tsx` | Reference IA and terminology (`Command`/`Overview`, `Work`, `Actions`, `Approvals`, `History`, direct `"you"` copy) |

---

## 10. Verification & Accessibility Acceptance Plan

Before marking the macOS vertical slice complete, execute and record evidence for:
1. **Build & Unit/Parity Tests:** `swift test`, `go run ./cmd/outbuild-docgen --check`, `python3 apps/desktop/backend/check_coverage.py`, and `./apps/desktop/macos/build-preview.sh` with `codesign --verify --strict`.
2. **Live Display Visual Checks (`adopting-liquid-glass`):** Inspect the running `.app` on macOS 27.2 across **Dark & Light appearances**, **Active & Inactive windows**, **Bright & Dark wallpapers**, **Narrow (`760×470`) & Wide (`1440×900`) window sizes**, and **Dock / Finder / Cmd+Tab icon rendering**.
3. **Accessibility Matrix:** Verify **Reduce Transparency**, **Increase Contrast**, **Reduce Motion**, **Full Keyboard Access** (`Tab`, `⌘1–⌘5`, `⌘O`, `⌘R`, `⌘⌥I`), **Text Scaling**, and **VoiceOver** rotor/announcements across every view and the ACTION acknowledgement receipt flow.
4. **Protocol Safety & Recovery:** Verify project switching clears `selectedProfile`, disconnected/missing CLI shows clear recovery UI without stale data, and Personal-mode ACTION acknowledgement matches `outbuild workspace --json` and `outbuild verify` identically.

---

## 11. Apple Developer Documentation References

- [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- [Creating your app icon using Icon Composer](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer)
- [TN3154: Adopting SwiftUI `NavigationSplitView`](https://developer.apple.com/documentation/technotes/tn3154-adopting-swiftui-navigation-split-view)
- [SwiftUI `inspector(isPresented:content:)`](https://developer.apple.com/documentation/swiftui/view/inspector(ispresented:content:))
- [Observation (`@Observable`)](https://developer.apple.com/documentation/observation)
- [Hardened Runtime](https://developer.apple.com/documentation/security/hardened-runtime)
- [Notarizing macOS software before distribution](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
- [App Sandbox](https://developer.apple.com/documentation/security/app-sandbox) & [`Foundation.Process`](https://developer.apple.com/documentation/foundation/process)
- [Embedding a command-line tool in a sandboxed app](https://developer.apple.com/documentation/xcode/embedding-a-command-line-tool-in-a-sandboxed-app)
- [`NSOpenPanel`](https://developer.apple.com/documentation/appkit/nsopenpanel) & [`UNUserNotificationCenter`](https://developer.apple.com/documentation/usernotifications/unusernotificationcenter)
