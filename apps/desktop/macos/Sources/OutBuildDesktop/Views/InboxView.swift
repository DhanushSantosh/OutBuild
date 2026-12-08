import SwiftUI

struct InboxView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case attention = "Needs Action"

        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var filter: Filter = .all

    private var entries: [InboxEntry] {
        let base = filter == .attention
            ? workspace.allInboxEntries.filter(\.needsAttention)
            : workspace.allInboxEntries
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.sender.localizedCaseInsensitiveContains(q)
                || $0.preview.localizedCaseInsensitiveContains(q)
                || $0.badge.localizedCaseInsensitiveContains(q)
        }
    }

    private var selectedEntry: InboxEntry? {
        if let id = workspace.selectedInboxID, let found = entries.first(where: { $0.id == id }) {
            return found
        }
        return entries.first
    }

    var body: some View {
        HSplitView {
            listPane
                .frame(minWidth: 270, idealWidth: 320, maxWidth: 400)

            detailPane
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OutBuildTheme.readingCanvas)
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            HStack {
                GlassFilterBar(
                    options: Filter.allCases,
                    selection: $filter,
                    label: \.rawValue,
                    count: { $0 == .attention ? workspace.totalAttentionCount : workspace.allInboxEntries.count }
                )
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().overlay(OutBuildTheme.hairline)

            if entries.isEmpty {
                ContentUnavailableView(
                    filter == .attention ? "All caught up" : "Inbox is quiet",
                    systemImage: filter == .attention ? "checkmark.circle" : "tray",
                    description: Text(
                        filter == .attention
                            ? "No pending actions or approvals need your sign-off right now."
                            : "Messages, handoffs, and pending approvals appear here."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(entries) { entry in
                            inboxRow(entry, selected: selectedEntry?.id == entry.id)
                        }
                    }
                    .padding(8)
                }
                .outbuildScrollEdge()
            }
        }
        .background(OutBuildTheme.listCanvas)
    }

    private func inboxRow(_ entry: InboxEntry, selected: Bool) -> some View {
        Button {
            workspace.selectedInboxID = entry.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if entry.needsAttention {
                        Circle()
                            .fill(OutBuildTheme.signal)
                            .frame(width: 6.5, height: 6.5)
                    }
                    Text(entry.sender)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(entry.badge)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(OutBuildTheme.statusColor(entry.needsAttention ? "PENDING" : entry.badge))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            OutBuildTheme.statusColor(entry.needsAttention ? "PENDING" : entry.badge).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )

                    Spacer()

                    Text(OutBuildDates.relative(entry.date))
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }

                Text(entry.title)
                    .font(.system(size: 13, weight: entry.needsAttention ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(entry.preview.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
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
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        switch entry.target {
                        case .action(let id):
                            actionOrMessageReader(id: id, entry: entry)
                        case .message(let id):
                            actionOrMessageReader(id: id, entry: entry)
                        case .approval(let id):
                            approvalInlineReader(id: id, entry: entry)
                        }
                    }
                    .frame(maxWidth: 700, alignment: .leading)
                    .padding(.horizontal, 32)
                    .padding(.top, 28)
                    .padding(.bottom, 88)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .outbuildScrollEdge()

                floatingActionDock(for: entry)
            }
            .background(OutBuildTheme.readingCanvas)
        } else {
            ContentUnavailableView(
                "Select a message",
                systemImage: "envelope.open",
                description: Text("Choose an item from your inbox to read the full brief and recipients.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(OutBuildTheme.readingCanvas)
        }
    }

    private func actionOrMessageReader(id: String, entry: InboxEntry) -> some View {
        let message = workspace.inboxMessages[id]
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ScopeChip(text: entry.badge, tint: OutBuildTheme.statusColor(entry.badge))
                    StatusDotLabel(status: entry.status)
                    Spacer()
                    if let seq = message?.created_sequence {
                        Text("#\(seq)")
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                }

                Text(entry.title)
                    .font(.system(size: 22, weight: .semibold))
                    .textSelection(.enabled)

                HStack(spacing: 12) {
                    Label(entry.sender, systemImage: "person.crop.circle")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    if let date = entry.date {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    if let taskID = entry.taskID, !taskID.isEmpty {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Button {
                            workspace.jump(to: .task(taskID))
                        } label: {
                            Label(taskID, systemImage: "checklist")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(OutBuildTheme.signal)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let recipients = message?.recipientList, !recipients.isEmpty {
                ChipFlowLayout(spacing: 6) {
                    ForEach(recipients, id: \.principal) { r in
                        ScopeChip(
                            text: "\(r.principal) · \(r.status.lowercased())",
                            icon: OutBuildTheme.statusIcon(r.status),
                            tint: OutBuildTheme.statusColor(r.status)
                        )
                    }
                }
            }

            Divider().overlay(OutBuildTheme.hairline)

            MarkdownDocumentView(
                source: message?.cleanBody.isEmpty == false ? message!.cleanBody : entry.preview,
                onCopy: workspace.copyToClipboard
            )
        }
    }

    private func approvalInlineReader(id: String, entry: InboxEntry) -> some View {
        let approval = workspace.allApprovals.first(where: { $0.id == id })
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ScopeChip(text: "\(approval?.tier ?? "HUMAN") APPROVAL", icon: "lock.shield.fill", tint: OutBuildTheme.caution)
                    StatusDotLabel(status: approval?.status ?? entry.status)
                }

                Text(approval?.action ?? entry.title)
                    .font(.system(size: 22, weight: .semibold))
                    .textSelection(.enabled)
            }

            if let reason = approval?.reason, !reason.isEmpty {
                Text(reason)
                    .font(.system(size: 14))
                    .lineSpacing(4)
                    .foregroundStyle(.primary.opacity(0.9))
                    .textSelection(.enabled)
            }

            Divider().overlay(OutBuildTheme.hairline)

            VStack(spacing: 2) {
                MetadataFieldRow(label: "Approval ID", value: id, monospaced: true, onCopy: workspace.copyToClipboard)
                if let req = approval?.requester {
                    MetadataFieldRow(label: "Requested by", value: req, monospaced: true)
                }
                if let aff = approval?.affectedList, !aff.isEmpty {
                    MetadataFieldRow(label: "Affected", value: aff.joined(separator: ", "), monospaced: true)
                }
                if let exp = approval?.expiresDate {
                    MetadataFieldRow(label: "Expires", value: exp.formatted(date: .abbreviated, time: .shortened))
                }
            }

            Divider().overlay(OutBuildTheme.hairline)

            Text("Elevated approvals stay bound to your passphrase-protected signing key in the CLI or TUI.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func floatingActionDock(for entry: InboxEntry) -> some View {
        switch entry.target {
        case .action(let id) where workspace.actions[id]?.status == "PENDING":
            HStack(spacing: 12) {
                if workspace.canAcknowledge {
                    Text("Sign as \(workspace.currentActor)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await workspace.acknowledge(id) }
                    } label: {
                        Label("Sign & Acknowledge", systemImage: "checkmark.seal.fill")
                    }
                    .outbuildGlassButton(prominent: true)
                    .controlSize(.regular)
                } else if let preferred = workspace.preferredLocalProfile {
                    Text("Read-only mode")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await workspace.acknowledgeAs(actionID: id, profileID: preferred.id) }
                    } label: {
                        Label("Sign as \(preferred.actor)", systemImage: "key.fill")
                    }
                    .outbuildGlassButton(prominent: true)
                    .controlSize(.regular)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .outbuildGlassCapsule(interactive: true)
            .padding(.bottom, 20)

        case .approval(let id) where workspace.allApprovals.first(where: { $0.id == id })?.status == "PENDING":
            HStack(spacing: 10) {
                Button {
                    workspace.copyToClipboard("ob approval approve --id \(id)", label: "approve command")
                } label: {
                    Label("Copy Approve CLI", systemImage: "terminal")
                }
                .outbuildGlassButton(prominent: true)
                .controlSize(.regular)

                Button {
                    workspace.copyToClipboard("ob approval reject --id \(id)", label: "reject command")
                } label: {
                    Text("Copy Reject")
                }
                .outbuildGlassButton(prominent: false)
                .controlSize(.regular)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .outbuildGlassCapsule(interactive: true)
            .padding(.bottom, 20)

        default:
            EmptyView()
        }
    }
}
