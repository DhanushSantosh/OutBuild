# OutBuild native desktop

Phase 7 uses a separate native app for each OS. The clients share the OutBuild
project and its CLI contract. Each client chooses the controls and packaging
appropriate to its platform. The first desktop delivery targets macOS.

| Platform | Implementation | First preview target | Distribution work |
| --- | --- | --- | --- |
| macOS | Swift, SwiftUI and AppKit | Apple Silicon macOS | Build a local .app. Validate Intel and the oldest supported system before setting the support matrix. Add Developer ID signing and notarization at release. |
| Windows | C#, WinUI 3 and Windows App SDK | Coming Soon | Build with Visual Studio on a Windows runner, validate Windows App SDK deployment, then test MSIX installation, repair and removal. Test arm64 separately. |
| Linux | Rust, GTK 4 and Libadwaita | Coming Soon | Test Wayland and GTK accessibility first. Verify the sandbox, project folder access and host CLI/daemon access before selecting Flatpak or a distro package. |

[SwiftUI split navigation](https://developer.apple.com/documentation/technotes/tn3154-adopting-swiftui-navigation-split-view) · [WinUI 3](https://learn.microsoft.com/en-us/windows/apps/winui) · [GTK 4 and Libadwaita](https://gtk-rs.org/gtk4-rs/stable/latest/book/libadwaita.html)

## Ownership and design dependency

Antigravity owns the native frontends and reusable visual assets. The desktop
redesign follows the finalized site design system. Use the same navigation,
workflow states, terminology, brand assets and semantic tokens across the
three native apps. On macOS, use the adopting-liquid-glass skill for system
chrome, controls, accessibility checks and the native app icon.

Codex owns the [shared backend and capability parity gate](backend/README.md).
The macOS preview uses Antigravity’s OutBuild visual assets and native Liquid
Glass controls on supported macOS versions.

## Shared contract

- Use the installed Core candidate and versioned `outbuild/v1` JSON responses.
  Pass the selected project path and an explicit profile for mutations. The
  OutBuild CLI resolves authorization and the existing authority signs and
  commits events. The native apps handle no private keys.
- Read project status, open ACTIONs, work ownership and pending approvals
  through the shared workspace contract. An acknowledgement uses
  `message ack` and shows its signed receipt. The app can pass privileged
  commands to the installed CLI in Terminal for interactive signing. The CLI
  and authority enforce the operation's role and signing requirements.
- Show failures from disconnected or stale data. A verified Team cache remains
  readable during an outage, with governed writes disabled until the authority
  is reachable. Project switching clears the selected signing identity.
  Verify signed history by calling `outbuild verify`.

## macOS local preview

With the CLI installed at `~/.local/bin/outbuild`, build and open the app:

```sh
./macos/build-preview.sh "$PWD/preview-macos"
open "$PWD/preview-macos/OutBuild.app"
```

From the app, open an existing project and select a local OutBuild profile
from the sidebar. A verified Personal project or an online, verified Team
project can acknowledge ACTIONs and create tasks under the selected identity.
The project opens in read-only mode each time you switch folders.

Open **Workspace → CLI Commands** (Shift–Command–K) for commands and flags beyond
the dedicated workspace screens. Choose the working folder and signing profile,
enter the arguments, and run the command in the app. The command window opens
interactive signing and long-running commands in Terminal. Build the CLI from
the same checkout to get the complete versioned command catalog.

The build script creates an ad-hoc signed local preview on the host
architecture. It uses the separately installed CLI. Set `OUTBUILD_DESKTOP_CLI`
to an absolute CLI path when launching the app executable from Terminal to
test another build.

## Implementation lanes

- **macOS.** Use the native folder panel, profile picker and sidebar in the
  SwiftUI preview. The first signed workspace journey passed against both
  Personal and Team projects. Keep operating system compatibility,
  accessibility, and the complete capability inventory in preview acceptance.
- **Windows.** Build the first WinUI window with a native folder picker,
  profile selection and the same ACTION workflow. Use `ProcessStartInfo`
  argument lists and capture JSON without a console window. Exercise paths
  with spaces, Unicode, the CLI's named-pipe daemon discovery, and deployment
  of the packaged WinUI dependencies on a clean Windows VM.
- **Linux.** Build the GtkApplication and Libadwaita navigation first on the
  selected test distribution. Use GIO subprocess argument vectors and test
  host-path and Unix-socket reachability. Test the folder picker and Orca
  before deciding whether the first package can run with sandbox restrictions.

## Native acceptance sequence

1. On each supported platform, attach a disposable Personal project, choose a
   registered profile, inspect an unresolved ACTION, and acknowledge it once.
   Confirm the signer and new event in the CLI.
2. Switch projects. Confirm that the previous write profile is cleared. Exercise
   a failed connection and recovery. Run the same workflow in Team mode before
   enabling Team-mode mutations.
3. Test keyboard navigation and the platform screen reader (VoiceOver,
   Narrator, or Orca), text scaling, package installation, clean removal and
   rollback. Approve the platform support matrix only after these runs.
