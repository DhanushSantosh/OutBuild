import SwiftUI

/// Native 3-column triage & reading workspace modeled after Apple Mail (macOS Tahoe) and Linear Inbox.
struct InboxView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case attention = "Needs Action"
        case unread = "Unread"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var filter: Filter = .all
    @State private var noteText = ""

    private var entries: [InboxEntry] {
        let base: [InboxEntry]
        switch filter {
        case .all: base = workspace.allInboxEntries
        case .attention: base = workspace.allInboxEntries.filter(\.needsAttention)
        case .unread: base = workspace.allInboxEntries.filter(\.isUnread)
        }
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.sender.localizedCaseInsensitiveContains(q)
                || $0.preview.localizedCaseInsensitiveContains(q)
                || $0.kind.localizedCaseInsensitiveContains(q)
        }
    }

    private var selectedEntry: InboxEntry? {
        if let id = workspace.selectedInboxID, let found = entries.first(where: { $0.id == id }) {
            return found
        }
        return entries.first
    }

    var body: some View {
        HStack(spacing: 0) {
            listColumn
                .frame(width: 305)

            Divider().overlay(OutBuildTheme.hairline)

            detailCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OutBuildTheme.editorialCanvas)
    }

    // MARK: - Middle Triage Column

    private var listColumn: some View {
        VStack(spacing: 0) {
            HStack {
                QuietFilterTabs(
                    options: Filter.allCases,
                    selection: $filter,
                    label: \.rawValue,
                    count: {
                        switch $0 {
                        case .all: return workspace.allInboxEntries.count
                        case .attention: return workspace.totalAttentionCount
                        case .unread: return workspace.allInboxEntries.filter(\.isUnread).count
                        }
                    }
                )
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider().overlay(OutBuildTheme.hairline)

            if entries.isEmpty {
                ContentUnavailableView(
                    filter == .all ? "Inbox is Quiet" : "All Caught Up",
                    systemImage: filter == .all ? "tray" : "checkmark.circle",
                    description: Text(
                        filter == .all
                            ? "Messages, agent handoffs, and pending approvals appear here."
                            : "Nothing pending requires your sign-off right now."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(entries) { entry in
                            inboxRow(entry, selected: selectedEntry?.id == entry.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .outbuildScrollEdge(.top)
            }
        }
        .background(OutBuildTheme.windowCanvas)
    }

    private func inboxRow(_ entry: InboxEntry, selected: Bool) -> some View {
        Button {
            workspace.selectedInboxID = entry.id
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if entry.needsAttention {
                        Circle()
                            .fill(OutBuildTheme.signal)
                            .frame(width: 6, height: 6)
                    }
                    Text(entry.sender)
                        .font(.system(size: 12.5, weight: entry.needsAttention ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if entry.kind != "FYI" {
                        Text(entry.kind.lowercased().capitalized)
                            .font(.system(size: 10.5))
                            .foregroundStyle(OutBuildTheme.statusColor(entry.needsAttention ? "ACTION" : entry.kind))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Text(OutBuildDates.shortStamp(entry.date))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                Text(entry.title)
                    .font(.system(size: 13, weight: entry.needsAttention ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(entry.preview.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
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
        .contextMenu {
            rowContextMenu(for: entry)
        }
    }

    @ViewBuilder
    private func rowContextMenu(for entry: InboxEntry) -> some View {
        switch entry.target {
        case .action(let id), .message(let id):
            Button("Reply…") {
                workspace.activeSheet = .composeMessage(replyTo: entry.sender, taskID: entry.taskID)
            }
            Divider()
            Button("Acknowledge") { Task { _ = await workspace.respondToMessage(id: id, verb: "ack") } }
            Button("Complete") { Task { _ = await workspace.respondToMessage(id: id, verb: "complete") } }
            Button("Resolve") { Task { _ = await workspace.respondToMessage(id: id, verb: "resolve") } }
            Button("Reject") { Task { _ = await workspace.respondToMessage(id: id, verb: "reject") } }
            Divider()
            Button("Inspect Details") {
                workspace.selectedInboxID = entry.id
                workspace.showInspector = true
            }
        case .approval(let id):
            Button("Open in Approvals") { workspace.jump(to: .approval(id)) }
        }
    }

    // MARK: - Editorial Reading Canvas

    @ViewBuilder
    private var detailCanvas: some View {
        if let entry = selectedEntry {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            StatusGlyph(status: entry.status, size: 12.5)
                            Text(entry.kind)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text(entry.sender)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                            if let date = entry.date {
                                Text("·")
                                    .foregroundStyle(.tertiary)
                                Text(date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let taskID = entry.taskID, !taskID.isEmpty {
                                Button {
                                    workspace.jump(to: .task(taskID))
                                } label: {
                                    Label(taskID, systemImage: "checklist")
                                        .font(.system(size: 11.5, design: .monospaced))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(OutBuildTheme.signal)
                            }
                        }

                        Text(entry.title)
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    }

                    Divider().overlay(OutBuildTheme.hairline)

                    detailBody(for: entry)
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, 40)
                .padding(.top, 28)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .outbuildScrollEdge([.top, .bottom])
            .safeAreaInset(edge: .bottom) {
                responseBar(for: entry)
            }
        } else {
            ContentUnavailableView(
                "No Selection",
                systemImage: "tray",
                description: Text("Select a message or press ⌘N to compose.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func detailBody(for entry: InboxEntry) -> some View {
        switch entry.target {
        case .action(let id), .message(let id):
            let msg = workspace.inboxMessages[id] ?? workspace.allMessagesMap[id]
            let text = msg?.cleanBody.isEmpty == false ? msg!.cleanBody : entry.preview
            MarkdownDocumentView(markdown: text) { code in
                workspace.copyToClipboard(code, label: "code")
            }

        case .approval(let id):
            if let ap = workspace.allApprovals.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(ap.reason ?? "No reason provided.")
                        .font(.system(size: 14))
                        .lineSpacing(4.5)
                        .foregroundStyle(.primary.opacity(0.92))
                        .textSelection(.enabled)

                    if !ap.affectedList.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Affected Scope")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            ForEach(ap.affectedList, id: \.self) { path in
                                Text(path)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.top, 6)
                    }
                }
            }
        }
    }

    /// Slim, native bottom response bar anchored cleanly via `.safeAreaInset(edge: .bottom)`.
    @ViewBuilder
    private func responseBar(for entry: InboxEntry) -> some View {
        VStack(spacing: 0) {
            Divider().overlay(OutBuildTheme.hairline)
            HStack(spacing: 10) {
                switch entry.target {
                case .action(let id), .message(let id):
                    TextField("Optional response note…", text: $noteText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    Button("Reply") {
                        workspace.activeSheet = .composeMessage(replyTo: entry.sender, taskID: entry.taskID)
                    }
                    .controlSize(.regular)

                    Menu("Respond") {
                        Button("Acknowledge") { runMessageVerb(id: id, verb: "ack") }
                        Button("Complete") { runMessageVerb(id: id, verb: "complete") }
                        Button("Resolve") { runMessageVerb(id: id, verb: "resolve") }
                        Divider()
                        Button("Reject", role: .destructive) { runMessageVerb(id: id, verb: "reject") }
                    }
                    .fixedSize()
                    .controlSize(.regular)

                    if entry.needsAttention {
                        if workspace.canAcknowledge, case .action = entry.target {
                            Button("Sign & Acknowledge") {
                                Task { await workspace.acknowledge(id) }
                            }
                            .outbuildGlassButton(prominent: true)
                            .disabled(workspace.busy)
                        } else if workspace.isReadOnly, let pref = workspace.preferredLocalProfile, case .action = entry.target {
                            Button("Sign as \(pref.actor)") {
                                Task { await workspace.acknowledgeAs(actionID: id, profileID: pref.id) }
                            }
                            .outbuildGlassButton(prominent: true)
                            .disabled(workspace.busy)
                        } else {
                            Button("Acknowledge") {
                                runMessageVerb(id: id, verb: "ack")
                            }
                            .outbuildGlassButton(prominent: true)
                            .disabled(workspace.busy)
                        }
                    }

                case .approval(let id):
                    if let ap = workspace.allApprovals.first(where: { $0.id == id }) {
                        Text("\(ap.tier) approval gate · \(ap.status)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Reject", role: .destructive) {
                            Task { _ = await workspace.rejectApproval(id: ap.id, reason: "Rejected from desktop") }
                        }
                        .disabled(workspace.busy || workspace.isReadOnly)

                        Button("Approve…") {
                            workspace.promptElevated(
                                title: "Approve \(ap.action)",
                                summary: ap.reason ?? "Approve governance request \(ap.id).",
                                impact: "Grants \(ap.tier) approval for \(ap.requester ?? "requester") on \(ap.id).",
                                command: ["approval", "approve", "--id", ap.id]
                            )
                        }
                        .outbuildGlassButton(prominent: true)
                        .disabled(workspace.busy)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(OutBuildTheme.windowCanvas)
        }
    }

    private func runMessageVerb(id: String, verb: String) {
        let note = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let ok = await workspace.respondToMessage(id: id, verb: verb, note: note.isEmpty ? nil : note)
            if ok { noteText = "" }
        }
    }
}
