import SwiftUI

/// Lean, calm macOS Menu Bar popover — zero custom background overrides so native popover translucency shines.
struct MenuBarPopoverView: View {
    @ObservedObject var workspace: Workspace
    let openMainWindow: () -> Void

    private var pendingEntries: [InboxEntry] {
        workspace.allInboxEntries.filter(\.needsAttention)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                OutwardFrameMark(size: 20, showTile: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.project?.lastPathComponent ?? "OutBuild")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(workspace.status?.integrity.verified == true
                         ? "Verified · \(workspace.currentActor)"
                         : "No project open")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    Task { await workspace.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(workspace.project == nil || workspace.busy)
                .help("Refresh")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider().overlay(OutBuildTheme.hairline)

            if workspace.project == nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Open a project to monitor actions, invocations, and approvals.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Button("Open Project…") {
                        openMainWindow()
                        workspace.chooseProject()
                    }
                    .outbuildGlassButton(prominent: true)
                    .controlSize(.small)
                }
                .padding(14)
            } else if pendingEntries.isEmpty {
                HStack(spacing: 9) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(OutBuildTheme.verified)
                    Text("All caught up — no pending actions.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Needs Action (\(pendingEntries.count))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.top, 10)

                    ForEach(pendingEntries.prefix(5)) { entry in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(OutBuildTheme.signal)
                                .frame(width: 6, height: 6)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                Text("\(entry.sender) · \(entry.kind)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if case .action(let actionID) = entry.target,
                               let profile = workspace.preferredLocalProfile {
                                Button("Ack") {
                                    Task { await workspace.acknowledgeAs(actionID: actionID, profileID: profile.id) }
                                }
                                .controlSize(.mini)
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            workspace.jump(to: .inbox(entry.id))
                            openMainWindow()
                        }
                    }
                }
                .padding(.bottom, 6)
            }

            Divider().overlay(OutBuildTheme.hairline)

            HStack {
                Button("Open OutBuild") {
                    openMainWindow()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))

                Spacer()

                if workspace.project != nil {
                    Button {
                        openMainWindow()
                        workspace.activeSheet = .composeMessage()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Compose Message")
                }

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 310)
    }
}
