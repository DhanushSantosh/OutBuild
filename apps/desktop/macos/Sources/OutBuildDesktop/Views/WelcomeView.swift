import SwiftUI

struct WelcomeView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        ZStack(alignment: .top) {
            OutBuildAmbientHorizon()

            VStack(spacing: 30) {
                Spacer(minLength: 24)

                VStack(spacing: 18) {
                    OutwardFrameMark(size: 62, animated: true, showTile: true)

                    VStack(spacing: 8) {
                        Text("Better software. Built together.")
                            .font(.system(size: 28, weight: .semibold))
                            .multilineTextAlignment(.center)

                        Text("Open an OutBuild project to coordinate with your coding agents, read governed docs, and verify every signed change.")
                            .font(.system(size: 13.5))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                    }
                }

                if workspace.busy {
                    ProgressView("Opening project…")
                        .controlSize(.regular)
                } else {
                    HStack(spacing: 10) {
                        Button {
                            workspace.chooseProject()
                        } label: {
                            Label("Open Project…", systemImage: "folder")
                                .padding(.horizontal, 6)
                        }
                        .outbuildGlassButton(prominent: true)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)

                        if let latest = workspace.recentProjects.first {
                            Button {
                                Task { await workspace.openInteractive(latest) }
                            } label: {
                                Label(latest.lastPathComponent, systemImage: "arrow.uturn.backward")
                            }
                            .outbuildGlassButton(prominent: false)
                            .controlSize(.large)
                        }
                    }
                }

                if let error = workspace.error {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(OutBuildTheme.halted)
                        Text(error)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Spacer()
                        Button("Dismiss") { workspace.dismissError() }
                            .buttonStyle(.plain)
                            .font(.caption)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .outbuildGlassPanel(cornerRadius: 12)
                    .frame(maxWidth: 480)
                }

                if !workspace.recentProjects.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("RECENT")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .tracking(1.0)
                                .foregroundStyle(.tertiary)
                            Spacer()
                            Button("Clear") { workspace.clearRecentProjects() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 8)

                        VStack(spacing: 2) {
                            ForEach(workspace.recentProjects, id: \.path) { url in
                                Button {
                                    Task { await workspace.openInteractive(url) }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "folder")
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(OutBuildTheme.signal)
                                        Text(url.lastPathComponent)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(.primary)
                                        Text(url.path)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxWidth: 480)
                }

                Spacer(minLength: 32)
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OutBuildTheme.readingCanvas)
    }
}
