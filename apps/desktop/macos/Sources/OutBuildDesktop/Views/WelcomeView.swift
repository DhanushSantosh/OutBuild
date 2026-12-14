import SwiftUI

/// Calm, minimal welcome canvas inspired by Things 3 and Apple Notes.
struct WelcomeView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 18) {
                OutwardFrameMark(size: 56, showTile: true)

                VStack(spacing: 6) {
                    Text("OutBuild")
                        .font(.system(size: 24, weight: .semibold))
                    Text("Open a project to review requests, follow your agents’ work and read shared documents.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 400)
                }

                HStack(spacing: 10) {
                    Button {
                        workspace.chooseProject()
                    } label: {
                        Label("Open Project…", systemImage: "folder")
                            .padding(.horizontal, 6)
                    }
                    .outbuildGlassButton(prominent: true)
                    .controlSize(.large)

                    Button {
                        workspace.activeSheet = .initProject
                    } label: {
                        Label("New Project…", systemImage: "folder.badge.plus")
                            .padding(.horizontal, 4)
                    }
                    .outbuildGlassButton(prominent: false)
                    .controlSize(.large)
                }
                .padding(.top, 4)
            }

            if !workspace.recentProjects.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recent Projects")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)

                    ForEach(workspace.recentProjects.prefix(5), id: \.path) { url in
                        Button {
                            Task { await workspace.openInteractive(url) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(url.lastPathComponent)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                    Text(url.path)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 440)
                .padding(.top, 34)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OutBuildTheme.windowCanvas)
    }
}
