import SwiftUI

/// Full-width signed audit console (`history`, live `watch`, and cryptographic `verify`).
/// Event receipts and JSON payloads display cleanly in the native right-hand `.inspector` (`⌘I`).
struct HistoryView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case signed = "Signed History"
        case live = "Live Watch"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    let status: ProjectStatus

    @State private var mode: Mode = .signed
    @State private var actorFilter = ""

    private var filteredEntries: [HistoryEntry] {
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return workspace.historyEntries.filter { entry in
            if !actorFilter.isEmpty && entry.event.actor != actorFilter { return false }
            guard !q.isEmpty else { return true }
            return entry.event.type.localizedCaseInsensitiveContains(q)
                || entry.event.actor.localizedCaseInsensitiveContains(q)
                || (entry.event.entity_id ?? "").localizedCaseInsensitiveContains(q)
                || "#\(entry.event.sequence)".contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header strip with chain integrity status, filter, and Verify action
            HStack(spacing: 12) {
                QuietFilterTabs(
                    options: Mode.allCases,
                    selection: $mode,
                    label: \.rawValue,
                    count: {
                        $0 == .signed ? workspace.historyEntries.count : workspace.liveStreamEvents.count
                    }
                )

                Spacer()

                if mode == .signed {
                    Picker("Actor", selection: $actorFilter) {
                        Text("All Actors").tag("")
                        ForEach(workspace.allAgents) { agent in
                            Text(agent.display_name).tag(agent.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    .controlSize(.small)

                    Button {
                        Task { await workspace.verify() }
                    } label: {
                        Label(
                            workspace.verification?.verified == true ? "Chain Verified" : "Verify Chain",
                            systemImage: workspace.verification?.verified == true ? "checkmark.seal.fill" : "checkmark.seal"
                        )
                        .font(.system(size: 12, weight: .medium))
                    }
                    .outbuildGlassButton(prominent: false)
                    .controlSize(.small)
                    .disabled(workspace.busy)
                } else {
                    Button {
                        workspace.toggleWatchStream()
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(workspace.watchActive ? OutBuildTheme.verified : Color.secondary.opacity(0.4))
                                .frame(width: 6.5, height: 6.5)
                            Text(workspace.watchActive ? "Stop Watch" : "Start Live Watch")
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .outbuildGlassButton(prominent: !workspace.watchActive)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 10)

            Divider().overlay(OutBuildTheme.hairline)

            if let v = workspace.verification {
                HStack(spacing: 8) {
                    Image(systemName: v.verified ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(v.verified ? OutBuildTheme.verified : OutBuildTheme.halted)
                    Text(v.verified ? "Cryptographic chain verified · \(v.events) signed events" : "Verification failed")
                        .font(.system(size: 12, weight: .medium))
                    Text("head \(String(v.head.prefix(16)))…")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 7)
                .background((v.verified ? OutBuildTheme.verified : OutBuildTheme.halted).opacity(0.08))
                Divider().overlay(OutBuildTheme.hairline)
            }

            if mode == .signed {
                signedHistoryList
            } else {
                liveWatchConsole
            }
        }
        .background(OutBuildTheme.windowCanvas)
    }

    @ViewBuilder
    private var signedHistoryList: some View {
        if filteredEntries.isEmpty {
            ContentUnavailableView(
                "No Matching Events",
                systemImage: "waveform.path.ecg",
                description: Text("Signed events from this project's tamper-evident log appear here.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filteredEntries) { entry in
                        let selected = workspace.selectedHistoryID == entry.id
                        HStack(spacing: 12) {
                            Text("#\(entry.event.sequence)")
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                                .frame(width: 48, alignment: .trailing)

                            Text(entry.event.type)
                                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.primary)
                                .frame(width: 175, alignment: .leading)
                                .lineLimit(1)

                            Text(entry.event.entity_id ?? "—")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Text(entry.event.actor)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(width: 100, alignment: .trailing)
                                .lineLimit(1)

                            Text(OutBuildDates.shortStamp(entry.date))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .frame(width: 38, alignment: .trailing)
                        }
                        .padding(.horizontal, 28)
                        .frame(height: 34)
                        .background(selected ? OutBuildTheme.selectionFill : Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            workspace.selectedHistoryID = entry.id
                            workspace.showInspector = true
                        }
                        Divider().overlay(OutBuildTheme.hairline).padding(.leading, 28)
                    }
                }
                .padding(.vertical, 4)
            }
            .outbuildScrollEdge(.top)
        }
    }

    @ViewBuilder
    private var liveWatchConsole: some View {
        if workspace.liveStreamEvents.isEmpty {
            ContentUnavailableView(
                workspace.watchActive ? "Listening for Events…" : "Live Watch Inactive",
                systemImage: "dot.radiowaves.left.and.right",
                description: Text("Start Live Watch to stream real-time events from `outbuild watch`.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(workspace.liveStreamEvents) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(item.timestamp.formatted(date: .omitted, time: .standard))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .frame(width: 68, alignment: .leading)
                            Text(item.stream)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(OutBuildTheme.signal)
                                .frame(width: 72, alignment: .leading)
                            Text(item.line)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.primary.opacity(0.9))
                                .textSelection(.enabled)
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 3)
                    }
                }
                .padding(.vertical, 10)
            }
            .outbuildScrollEdge(.top)
        }
    }
}
