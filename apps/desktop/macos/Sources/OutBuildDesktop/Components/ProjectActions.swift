import AppKit
import SwiftUI

/// What can be done with a listed project, from the rail or from Home.
struct ProjectActions: View {
    @ObservedObject var workspace: Workspace
    let project: DiscoveredProject
    @Binding var pendingRemoval: DiscoveredProject?

    private var isRegistered: Bool { project.isRegistered && project.projectID != nil }

    var body: some View {
        if project.existsOnDisk {
            Button("Open Project") { workspace.show(project) }
            ProjectMoveCommands(workspace: workspace, item: project)
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([project.url]) }
        }
        if isRegistered {
            Button("Update Project Folder…") { workspace.relocateProject(project) }
        }
        Divider()
        Button("Copy Path") { workspace.copyToClipboard(project.url.path, label: "project path") }
        if let id = project.projectID {
            Button("Copy Project ID") { workspace.copyToClipboard(id, label: "project ID") }
        }
        Divider()
        if isRegistered {
            Button("Remove from OutBuild…", role: .destructive) { pendingRemoval = project }
        } else {
            Button("Remove from Recent", role: .destructive) { Task { await workspace.removeProject(project) } }
        }
    }
}

extension View {
    /// Confirms removing a project from this Mac.
    func removeProjectAlert(_ pending: Binding<DiscoveredProject?>, workspace: Workspace) -> some View {
        alert(
            "Remove \"\(pending.wrappedValue?.name ?? "Project")\" from OutBuild?",
            isPresented: Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } }),
            presenting: pending.wrappedValue
        ) { project in
            Button("Remove Project", role: .destructive) { Task { await workspace.removeProject(project) } }
            Button("Cancel", role: .cancel) {}
        } message: { project in
            let count = project.profiles.count
            Text("This removes \(count) local signing \(count == 1 ? "profile" : "profiles") and saved Keychain credentials for \(project.projectID ?? project.name) on this Mac."
                + (project.existsOnDisk ? " Files in \(project.compactPath) are not deleted on disk." : ""))
        }
    }
}

struct ErrorStrip: View {
    let message: String
    var retry: (() -> Void)? = nil
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(OutBuildTheme.halted)
                .accessibilityHidden(true)
            Text(message)
                .font(.system(size: 12.5))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let retry { Button("Retry", action: retry).controlSize(.small) }
            Button(action: dismiss) { Image(systemName: "xmark").font(.caption) }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss Error")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(OutBuildTheme.halted.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
