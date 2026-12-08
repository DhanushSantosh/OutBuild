import AppKit
import SwiftUI

/// Ambient macOS Menu Bar popover showing live OutBuild attention items without switching windows.
struct MenuBarPopoverView: View {
    @ObservedObject var workspace: Workspace
    let openMainWindow: () -> Void

    private var urgentItems: [InboxEntry] {
        Array(workspace.allInboxEntries.filter(\.needsAttention).prefix(5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                OutwardFrameMark(size: 22, animated: false, showTile: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.project?.lastPathComponent ?? "OutBuild")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if let status = workspace.status {
                        Text("\(workspace.currentActor) · \(status.integrity.event_count) signed events")
                            .font(.system(size: 10.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No project open")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let status = workspace.status {
                    Circle()
                        .fill(status.integrity.verified ? OutBuildTheme.verified : OutBuildTheme.halted)
                        .frame(width: 7, height: 7)
                }
            }

            Divider().overlay(OutBuildTheme.hairline)

            if workspace.project == nil {
                Button {
                    openMainWindow()
                    workspace.chooseProject()
                } label: {
                    Label("Open OutBuild Project…", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .outbuildGlassButton(prominent: true)
            } else if urgentItems.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(OutBuildTheme.verified)
                    Text("No pending actions or approvals.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("NEEDS YOUR ATTENTION")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)

                    ForEach(urgentItems) { item in
                        Button {
                            workspace.jump(to: .inbox(item.id))
                            openMainWindow()
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(OutBuildTheme.signal)
                                    .frame(width: 6, height: 6)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(item.badge) · from \(item.sender)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().overlay(OutBuildTheme.hairline)

            HStack(spacing: 8) {
                Button("Open Workspace") {
                    openMainWindow()
                }
                .outbuildGlassButton(prominent: false)
                .controlSize(.small)

                if workspace.project != nil {
                    Button {
                        Task { await workspace.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .outbuildGlassButton(prominent: false)
                    .controlSize(.small)
                    .disabled(workspace.busy)
                }

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 310)
    }
}
