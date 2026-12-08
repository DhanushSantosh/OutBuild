import SwiftUI

struct WelcomeView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 16) {
                    OutwardFrameMark(size: 64, animated: true, showTile: true)

                    VStack(spacing: 8) {
                        Text("OUTBUILD WORKSPACE")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .tracking(1.6)
                            .foregroundStyle(OutBuildTheme.signal)

                        Text("Better software. Built together.")
                            .font(.system(size: 28, weight: .semibold))
                            .multilineTextAlignment(.center)

                        Text("Open an initialized OutBuild project to inspect agent coordination, acknowledge open actions, review pending approvals, and verify your signed event chain.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                    }
                }

                if workspace.busy {
                    ProgressView("Opening project…")
                        .controlSize(.regular)
                        .padding(.vertical, 8)
                } else {
                    HStack(spacing: 12) {
                        Button {
                            workspace.chooseProject()
                        } label: {
                            Label("Open OutBuild Project…", systemImage: "folder.badge.plus")
                                .padding(.horizontal, 6)
                        }
                        .outbuildGlassButton(prominent: true)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)

                        if let latest = workspace.recentProjects.first {
                            Button {
                                Task { await workspace.open(latest) }
                            } label: {
                                Label("Reopen \(latest.lastPathComponent)", systemImage: "arrow.uturn.backward")
                            }
                            .outbuildGlassButton(prominent: false)
                            .controlSize(.large)
                        }
                    }
                }

                if let error = workspace.error {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(OutBuildTheme.halted)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Could not open project")
                                .font(.headline)
                            Text(error)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        Spacer()
                        Button("Dismiss") { workspace.dismissError() }
                            .buttonStyle(.borderless)
                            .font(.caption)
                    }
                    .outbuildCard(padding: 14)
                    .frame(maxWidth: 520)
                }

                if !workspace.recentProjects.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("RECENT PROJECTS")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .tracking(1.1)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Clear") { workspace.clearRecentProjects() }
                                .buttonStyle(.borderless)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        VStack(spacing: 0) {
                            ForEach(Array(workspace.recentProjects.enumerated()), id: \.element.path) { idx, url in
                                Button {
                                    Task { await workspace.open(url) }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "folder.fill")
                                            .foregroundStyle(OutBuildTheme.signal)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(url.lastPathComponent)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Text(url.path)
                                                .font(.system(.caption, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if idx < workspace.recentProjects.count - 1 {
                                    Divider().overlay(OutBuildTheme.hairline)
                                }
                            }
                        }
                        .background(OutBuildTheme.surface, in: RoundedRectangle(cornerRadius: OutBuildTheme.cardRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: OutBuildTheme.cardRadius, style: .continuous)
                                .strokeBorder(OutBuildTheme.hairline, lineWidth: 1)
                        )
                    }
                    .frame(maxWidth: 520)
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .background(OutBuildTheme.canvas)
        .outbuildScrollEdge()
    }
}
