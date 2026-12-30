import AppKit
import SwiftUI

/// Dev-only visual QA snapshot runner triggered exclusively when `OUTBUILD_SNAPSHOT_DIR` is set.
/// Captures crisp PNG renders of all workspaces in both Light and Dark mode without requiring
/// Screen Recording TCC permission, enabling pixel-level visual inspection before handoff.
@MainActor
enum OutBuildSnapshotHarness {
    static func runIfRequested(workspace: Workspace) async {
        guard let outputDir = ProcessInfo.processInfo.environment["OUTBUILD_SNAPSHOT_DIR"],
              !outputDir.isEmpty else { return }

        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        workspace.hideSetupForSnapshots()
        // Wait until project & full hydration settle (up to 6s)
        for _ in 0..<30 {
            if workspace.status != nil && !workspace.busy && !workspace.hydratingDetails { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        try? await Task.sleep(for: .milliseconds(350))

        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 400 }) ?? NSApp.windows.first else {
            NSApp.terminate(nil)
            return
        }

        let requestedWidth = ProcessInfo.processInfo.environment["OUTBUILD_SNAPSHOT_WIDTH"].flatMap(Int.init)
        let width = requestedWidth.map { min(max($0, 920), 1600) } ?? 1280
        let requestedHeight = ProcessInfo.processInfo.environment["OUTBUILD_SNAPSHOT_HEIGHT"].flatMap(Int.init)
        let height = requestedHeight.map { min(max($0, 600), 1200) } ?? 800
        window.setContentSize(NSSize(width: width, height: height))
        window.displayIfNeeded()

        let captures: [(String, Bool, WorkspaceSection, Bool, Bool)] = [
            ("00-projects-hub", true, .inbox, false, false),
            ("00-overview", false, .overview, false, false),
            ("01-inbox", false, .inbox, false, false),
            ("01-evidence", false, .inbox, false, false),
            ("01-timeline", false, .inbox, false, false),
            ("02-work", false, .work, false, false),
            ("03-work-inspector", false, .work, true, false),
            ("05-documents", false, .documents, false, false),
            ("06-activity", false, .activity, true, false),
            ("07-agents", false, .agents, false, false),
            ("08-approvals", false, .approvals, false, false),
            ("09-project", false, .project, false, false),
            ("10-command-palette", false, .work, false, true)
        ]

        let appearances: [(String, NSAppearance.Name)] = [
            ("dark", .darkAqua),
            ("light", .aqua)
        ]

        for (modeLabel, appearanceName) in appearances {
            let appearance = NSAppearance(named: appearanceName)
            NSApp.appearance = appearance
            window.appearance = appearance
            try? await Task.sleep(for: .milliseconds(350))
            for (slug, showHub, sec, inspector, palette) in captures {
                workspace.showProjectsHub = showHub
                workspace.section = sec
                if slug == "01-evidence" || slug == "01-timeline" {
                    guard let linked = workspace.allInboxEntries.first(where: { entry in
                        entry.taskID.flatMap { workspace.detailedTasks[$0] } != nil
                    }) else { continue }
                    workspace.jump(to: .inbox(linked.id))
                    workspace.inboxSurface = slug == "01-evidence" ? .evidence : .timeline
                }
                workspace.showInspector = inspector
                workspace.showCommandPalette = palette
                try? await Task.sleep(for: .milliseconds(280))
                window.layoutIfNeeded()
                window.displayIfNeeded()
                try? await Task.sleep(for: .milliseconds(120))

                if let targetView = window.contentView?.superview ?? window.contentView {
                    savePNG(of: targetView, to: dirURL.appendingPathComponent("\(modeLabel)-\(slug).png"))
                }
            }
        }

        workspace.showCommandPalette = false
        workspace.showInspector = false
        NSApp.terminate(nil)
    }

    private static func savePNG(of view: NSView, to url: URL) {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}
