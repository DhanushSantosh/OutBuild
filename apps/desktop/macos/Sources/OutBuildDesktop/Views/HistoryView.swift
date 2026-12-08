import SwiftUI

struct HistoryView: View {
    @ObservedObject var workspace: Workspace
    let status: ProjectStatus

    private var entries: [HistoryEntry] {
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return workspace.historyEntries }
        return workspace.historyEntries.filter {
            $0.event.type.localizedCaseInsensitiveContains(q)
                || $0.event.actor.localizedCaseInsensitiveContains(q)
                || ($0.event.entity_id?.localizedCaseInsensitiveContains(q) ?? false)
                || String($0.event.sequence).contains(q)
        }
    }

    private var selectedEntry: HistoryEntry? {
        if let id = workspace.selectedHistoryID, let found = entries.first(where: { $0.id == id }) {
            return found
        }
        return entries.first
    }

    var body: some View {
        VStack(spacing: 0) {
            integrityStrip
            Divider().overlay(OutBuildTheme.hairline)

            HSplitView {
                listPane
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 420)

                detailPane
                    .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(OutBuildTheme.readingCanvas)
    }

    private var integrityStrip: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: chainVerified ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(chainVerified ? OutBuildTheme.verified : OutBuildTheme.halted)
                Text(chainVerified ? "Signed Chain Verified" : "Integrity Attention")
                    .font(.system(size: 13, weight: .semibold))
                Text("·")
                    .foregroundStyle(.tertiary)
                Text("\(status.integrity.event_count) events · \(status.integrity.connectivity)")
                    .font(.system(size: 12, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if let v = workspace.verification {
                ScopeChip(text: "head \(String(v.head.prefix(12)))", icon: "number", tint: OutBuildTheme.verified)
            }

            Spacer()

            Button {
                Task { await workspace.verify() }
            } label: {
                Label("Verify Chain", systemImage: "checkmark.shield")
            }
            .outbuildGlassButton(prominent: false)
            .controlSize(.small)
            .disabled(workspace.busy)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(OutBuildTheme.listCanvas)
    }

    private var chainVerified: Bool {
        workspace.verification?.verified ?? status.integrity.verified
    }

    private var listPane: some View {
        Group {
            if entries.isEmpty {
                ContentUnavailableView(
                    workspace.hydratingDetails ? "Loading signed events…" : "No events in view",
                    systemImage: "clock.arrow.circlepath"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(entries) { entry in
                            eventRow(entry, selected: selectedEntry?.id == entry.id)
                        }
                    }
                    .padding(8)
                }
                .outbuildScrollEdge()
            }
        }
        .background(OutBuildTheme.listCanvas)
    }

    private func eventRow(_ entry: HistoryEntry, selected: Bool) -> some View {
        Button {
            workspace.selectedHistoryID = entry.id
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Text("#\(entry.event.sequence)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(OutBuildTheme.signal)
                    .frame(width: 40, alignment: .trailing)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.event.type)
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(entry.event.actor)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        if let entity = entry.event.entity_id, !entity.isEmpty {
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text(entity)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer()

                Text(OutBuildDates.relative(entry.date))
                    .font(.system(size: 10, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? OutBuildTheme.selectionFill : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detailPane: some View {
        if let entry = selectedEntry {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            ScopeChip(text: "EVENT #\(entry.event.sequence)", icon: "link", tint: OutBuildTheme.signal)
                            if entry.receipt?.signature != nil {
                                ScopeChip(text: "ED25519 SIGNED", icon: "checkmark.seal.fill", tint: OutBuildTheme.verified)
                            }
                        }

                        Text(entry.event.type)
                            .font(.system(size: 22, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)

                        if let date = entry.date {
                            Text(date.formatted(date: .long, time: .standard))
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Divider().overlay(OutBuildTheme.hairline)

                    VStack(spacing: 2) {
                        MetadataFieldRow(label: "Event ID", value: entry.event.id, monospaced: true, onCopy: workspace.copyToClipboard)
                        MetadataFieldRow(label: "Signed By", value: entry.event.actor, monospaced: true)
                        if let entity = entry.event.entity_id, !entity.isEmpty {
                            MetadataFieldRow(label: "Entity", value: entity, monospaced: true, onCopy: workspace.copyToClipboard)
                        }
                        if let fp = entry.event.actor_key_fingerprint {
                            MetadataFieldRow(label: "Actor Key", value: fp, monospaced: true, onCopy: workspace.copyToClipboard)
                        }
                        if let hash = entry.event.hash {
                            MetadataFieldRow(label: "Event SHA-256", value: hash, monospaced: true, onCopy: workspace.copyToClipboard)
                        }
                        if let authKey = entry.receipt?.key_fingerprint {
                            MetadataFieldRow(label: "Authority Key", value: authKey, monospaced: true, onCopy: workspace.copyToClipboard)
                        }
                        if let sig = entry.receipt?.signature {
                            MetadataFieldRow(label: "Signature", value: sig, monospaced: true, onCopy: workspace.copyToClipboard)
                        }
                    }

                    if let v = workspace.verification {
                        Divider().overlay(OutBuildTheme.hairline)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("VERIFIED CHAIN HEAD")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .tracking(0.9)
                                .foregroundStyle(OutBuildTheme.verified)
                            MetadataFieldRow(label: "Events Checked", value: "\(v.events)", monospaced: true)
                            MetadataFieldRow(label: "Head Hash", value: v.head, monospaced: true, onCopy: workspace.copyToClipboard)
                        }
                    }
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(OutBuildTheme.readingCanvas)
            .outbuildScrollEdge()
        } else {
            ContentUnavailableView(
                "Select an event",
                systemImage: "clock.arrow.circlepath",
                description: Text("Inspect cryptographic hashes, signing keys, and authority receipts.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(OutBuildTheme.readingCanvas)
        }
    }
}
