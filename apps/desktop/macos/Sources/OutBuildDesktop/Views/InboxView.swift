import SwiftUI

struct InboxView: View {
    private struct ReadingPanel: Hashable {
        let entry: String?
        let surface: Workspace.InboxSurface
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case attention = "Needs You"
        case unread = "Unread"
        case waiting = "Waiting"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var confirmation: PendingReply?
    @AppStorage("dev.outbuild.desktop.showEvidence") private var showEvidence = true

    private var entries: [InboxEntry] {
        let query = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = workspace.inboxFilter == .waiting ? workspace.awaitingReplies : workspace.allInboxEntries
        return source.filter { item in
            if workspace.inboxFilter == .unread && !item.isUnread { return false }
            if workspace.inboxFilter == .attention && !item.needsAttention { return false }
            return query.isEmpty || [item.title, item.sender, item.preview, item.kind].contains {
                $0.localizedCaseInsensitiveContains(query)
            }
        }
    }

    var body: some View {
        let items = entries
        let selected = items.first { $0.id == workspace.selectedInboxID } ?? items.first
        let linkedTask = selected?.taskID.flatMap { workspace.detailedTasks[$0] }
        GeometryReader { outer in
        let showList = outer.size.width >= 760
        HStack(spacing: 0) {
        if showList {
            listColumn(items, selected: selected).frame(width: OutBuildMetrics.listColumn)
            Hairline(axis: .vertical)
        }
        VStack(spacing: 0) {
            if !showList || linkedTask != nil {
            HStack {
                if !showList {
                    Button("Inbox (\(items.count))", systemImage: "list.bullet") { workspace.browsingInbox = true }
                        .popover(isPresented: $workspace.browsingInbox) {
                            listColumn(items, selected: selected).frame(width: 350, height: 420)
                        }.disabled(items.isEmpty)
                }
                Spacer()
                if linkedTask != nil {
                    Picker("Review section", selection: $workspace.inboxSurface) {
                        ForEach(Workspace.InboxSurface.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    Spacer()
                    if !showList { filterMenu }
                } else {
                    QuietFilterTabs(options: Filter.allCases, selection: $workspace.inboxFilter, label: \.rawValue)
                }
            }.outbuildBar()
            }
            PanelSwap(selection: ReadingPanel(entry: selected?.id, surface: workspace.inboxSurface)) {
                if let entry = selected {
                    GeometryReader { geo in
                        let wide = geo.size.width >= 795
                        let task = linkedTask
                        HStack(spacing: 0) {
                            if workspace.inboxSurface == .timeline, let task {
                                timeline(task)
                                if wide {
                                    Hairline(axis: .vertical)
                                    discussion(entry, compact: true).frame(width: 355)
                                }
                            } else if workspace.expandedEvidence, let task {
                                evidence(task, expanded: true)
                                if wide {
                                    Hairline(axis: .vertical)
                                    discussion(entry, compact: true).frame(width: 355)
                                }
                            } else {
                                discussion(entry, compact: false)
                                if wide, showEvidence, let task {
                                    Hairline(axis: .vertical)
                                    evidence(task, expanded: false).frame(width: min(420, geo.size.width * 0.41))
                                }
                            }
                        }
                    }
                    .onChange(of: entry.id, initial: true) {
                        if workspace.selectedInboxID != entry.id { workspace.expandedEvidence = false }
                        workspace.selectedInboxID = entry.id
                    }
                } else {
                    ContentUnavailableView {
                        Label(workspace.hydratingDetails ? "Loading Inbox…" : "No messages here", systemImage: "tray")
                    } description: {
                        Text("Choose another filter, write a message or open your work.")
                    } actions: {
                        Button("Show All") { workspace.searchQuery = ""; workspace.inboxFilter = .all }
                        Button("Open Work") { workspace.jump(to: .section(.work)) }
                        Button("New Message…") { workspace.activeSheet = .composeMessage() }
                    }
                }
            }
        }
        }
        }
        .onChange(of: workspace.selectedInboxID) { workspace.browsingInbox = false }
        .sheet(item: $confirmation) { reply in
            VStack(alignment: .leading, spacing: 14) {
                Text("Send reply").font(.title2.bold())
                Text(reply.key.project.path).foregroundStyle(.secondary).textSelection(.enabled)
                HStack { Text("\(reply.key.actor) →"); ProviderMark(actor: reply.recipient); Text(reply.recipient) }
                Text(reply.subject).font(.headline)
                if let task = reply.task { Text("Task · \(task)") }
                ScrollView { Text(reply.body).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .outbuildScrollEdge()
                    .frame(height: 145)
                Text("Sends an FYI. This leaves the request and task open.").foregroundStyle(.secondary)
                if let error = workspace.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                HStack {
                    Button("Keep Editing") { confirmation = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Send Reply") {
                        Task {
                            if await workspace.sendReply(reply) { confirmation = nil }
                        }
                    }.keyboardShortcut(.defaultAction).disabled(!workspace.canMutate)
                }
            }.padding(OutBuildMetrics.sheet).frame(width: 480).interactiveDismissDisabled(workspace.busy)
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Filter", selection: $workspace.inboxFilter) {
                ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.inline)
        } label: {
            Label(workspace.inboxFilter.rawValue, systemImage: "line.3.horizontal.decrease.circle")
        }.menuStyle(.borderlessButton).fixedSize().help("Filter inbox")
    }

    private func listColumn(_ items: [InboxEntry], selected: InboxEntry?) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Inbox").font(.headline).accessibilityAddTraits(.isHeader)
                Text("\(items.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                filterMenu
            }.outbuildBar(gutter: OutBuildMetrics.columnGutter)
            if items.isEmpty {
                Text("No messages here").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(items) { item in
                            listRow(item, selected: selected?.id == item.id)
                        }
                    }.padding(.horizontal, OutBuildMetrics.rowInset).padding(.vertical, 6)
                }.outbuildScrollEdge()
            }
        }
    }

    private func listRow(_ item: InboxEntry, selected: Bool) -> some View {
        Button {
            workspace.selectedInboxID = item.id
            workspace.expandedEvidence = false
        } label: {
            HStack(alignment: .top, spacing: 10) {
                ProviderMark(actor: item.sender)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.title).font(.headline.weight(item.isUnread ? .bold : .semibold)).lineLimit(2)
                        Spacer(minLength: 4)
                        if let date = item.date {
                            Text(OutBuildDates.shortStamp(date))
                                .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.tertiary)
                        }
                    }
                    HStack(spacing: 5) {
                        if item.needsAttention {
                            Circle().fill(OutBuildTheme.caution).frame(width: 6, height: 6).accessibilityHidden(true)
                        }
                        Text("\(item.sender) · \(item.kind) · \(item.status.capitalized)")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, OutBuildMetrics.rowInset).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? OutBuildTheme.selectionFill : Color.clear, in: RoundedRectangle(cornerRadius: OutBuildMetrics.rowRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func timeline(_ task: DetailedTask) -> some View {
        let events = workspace.timeline(for: task.id)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(task.title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                Button("Open Task", systemImage: "checklist") { workspace.jump(to: .task(task.id)) }
                    .buttonStyle(.link)
                Text("Linked activity from the latest \(workspace.historyEntries.count) loaded project events.")
                    .font(.callout).foregroundStyle(.secondary)
                if events.isEmpty {
                    Text("No linked events in the loaded history.").foregroundStyle(.secondary)
                }
                ForEach(events) { item in
                    Button {
                        workspace.jump(to: .section(.activity))
                        workspace.selectedHistoryID = item.id
                        workspace.showInspector = true
                    } label: {
                        HStack(alignment: .top, spacing: 14) {
                            VStack(spacing: 8) {
                                ProviderMark(actor: item.event.actor, size: 23)
                                if item.id != events.last?.id {
                                    Rectangle().fill(.quaternary).frame(width: 1, height: 38)
                                }
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.event.type.replacingOccurrences(of: ".", with: " ").capitalized).font(.headline)
                                Text(item.event.actor)
                                Text("#\(item.event.sequence) · \(OutBuildDates.shortStamp(item.date))")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Inspect signed event")
                }
            }.outbuildReading().padding(.vertical, OutBuildMetrics.gutter)
        }
        .outbuildScrollEdge()
        .id(task.id)
    }

    private func discussion(_ entry: InboxEntry, compact: Bool) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("\(entry.kind) · \(entry.status.capitalized)")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(entry.title).font(.title.bold()).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                    HStack {
                        ProviderMark(actor: entry.sender, size: 26)
                        Text(entry.sender).bold()
                        if let date = entry.date { Text(date, style: .date).foregroundStyle(.secondary); Text(date, style: .time).foregroundStyle(.secondary) }
                    }
                    if workspace.inboxFilter == .waiting {
                        Text("Sent by you · Waiting on " + entry.sender).foregroundStyle(.secondary)
                    }
                    detailBody(for: entry)
                    if let id = entry.taskID {
                        Hairline()
                        Button {
                            workspace.jump(to: .task(id))
                        } label: {
                            Label(workspace.detailedTasks[id]?.title ?? id, systemImage: "checklist")
                                .multilineTextAlignment(.leading)
                        }.buttonStyle(.link).help("Open linked task")
                    }
                    if !compact, let task = entry.taskID, !task.isEmpty {
                        let related = workspace.messages(for: task).filter { msg in
                            entry.target != .message(id: msg.id) && entry.target != .action(id: msg.id)
                        }
                        if !related.isEmpty {
                            Hairline()
                            DisclosureGroup {
                                ForEach(related) { msg in
                                    HStack(alignment: .top, spacing: 12) {
                                        ProviderMark(actor: msg.from)
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(msg.from).bold()
                                            Text(msg.subject).foregroundStyle(.secondary)
                                            Text(msg.cleanBody).lineSpacing(4).textSelection(.enabled)
                                        }
                                    }
                                }
                            } label: {
                                Text("Task discussion (\(related.count))").font(.headline)
                            }
                        }
                    }
                }.outbuildReading().padding(.vertical, OutBuildMetrics.gutter)
            }
            .outbuildScrollEdge()
            responseBar(entry).outbuildNoticeArea(\.bottomBar)
        }.outbuildNoticeArea(\.page).id(entry.id)
    }

    private func evidence(_ task: DetailedTask, expanded: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // A toggle, not navigation: the toolbar's back button is the
                // app's only back control.
                Button(expanded ? "Collapse evidence" : "Expand evidence",
                       systemImage: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    workspace.expandedEvidence.toggle()
                }.buttonStyle(.plain).foregroundStyle(OutBuildTheme.signal).help("Toggle evidence (⌘E)")
                Hairline()
                Text("Linked task · \(task.status)").foregroundStyle(.secondary)
                Text(task.title).font(.system(size: expanded ? 30 : 22, weight: .semibold, design: .serif))
                if let owner = task.owner {
                    Button { workspace.jump(to: .agent(owner)) } label: {
                        HStack { ProviderMark(actor: owner); Text("Owner · \(owner)") }
                    }.buttonStyle(.plain)
                }
                Text(task.cleanSummary.isEmpty ? "No summary recorded." : task.cleanSummary)
                    .font(.system(size: expanded ? 18 : 16, design: .serif)).lineSpacing(5)
                if let ref = task.external_ref, !ref.isEmpty { Text(ref).foregroundStyle(.secondary) }
                ForEach(task.declaredResources, id: \.self) { Text($0).font(.body.monospaced()) }
                Button("Open Task") { workspace.jump(to: .task(task.id)) }
            }.textSelection(.enabled).outbuildReading().padding(.vertical, OutBuildMetrics.gutter)
        }
        .outbuildScrollEdge(canvas: OutBuildTheme.editorialCanvas)
        .background(OutBuildTheme.editorialCanvas)
    }

    @ViewBuilder
    private func detailBody(for entry: InboxEntry) -> some View {
        switch entry.target {
        case .review:
            Text("You’re the requested reviewer. Check the linked task and discuss changes with its owner.")
                .foregroundStyle(.secondary)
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

    @ViewBuilder private func responseBar(_ entry: InboxEntry) -> some View {
        switch entry.target {
        case .approval(let id):
            Button("Review Approval…") { workspace.jump(to: .approval(id)) }
                .outbuildGlassButton(prominent: true).padding()
        case .review(let id):
            HStack {
                Button("Ask for Changes…") { workspace.activeSheet = .composeMessage(replyTo: entry.sender, taskID: id) }
                Button("Open Task") { workspace.jump(to: .task(id)) }.outbuildGlassButton(prominent: true)
            }.padding()
        case .action(let id), .message(let id):
            if workspace.inboxFilter == .waiting {
                Button("Follow Up…") { workspace.activeSheet = .composeMessage(replyTo: entry.sender, taskID: entry.taskID) }.padding()
            } else if let project = workspace.project {
                let key = ReplyKey(project: project, actor: workspace.currentActor, message: id)
                let draft = Binding(get: { workspace.replyDrafts[key] ?? "" }, set: { workspace.replyDrafts[key] = $0 })
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Menu("Respond") {
                            Button("Compose Message…") { workspace.activeSheet = .composeMessage(replyTo: entry.sender, taskID: entry.taskID) }
                            if entry.status == "PENDING" || entry.status == "ACCEPTED" {
                                if entry.status == "PENDING" {
                                    Button("Acknowledge") { Task { _ = await workspace.respondToMessage(id: id, verb: "ack") } }
                                }
                                if entry.kind == "ACTION", entry.status == "ACCEPTED" {
                                    Button("Complete") { Task { _ = await workspace.respondToMessage(id: id, verb: "complete") } }
                                }
                                Button("Reject", role: .destructive) { Task { _ = await workspace.respondToMessage(id: id, verb: "reject") } }
                            }
                        }.fixedSize().disabled(!workspace.canMutate)
                        if !workspace.canMutate {
                            Text(workspace.busy ? "Updating…" : "Connect and verify to send").foregroundStyle(.secondary)
                        } else if entry.status == "PENDING", case .action = entry.target {
                            Button("Acknowledge") { Task { await workspace.acknowledge(id) } }
                        }
                    }
                    HStack {
                        TextField("Reply to \(entry.sender)…", text: draft, axis: .vertical)
                            .lineLimit(1...4).textFieldStyle(.plain).padding(12)
                            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                        Button("Review reply", systemImage: "arrow.up") {
                            confirmation = PendingReply(key: key, recipient: entry.sender, subject: "Re: " + entry.title,
                                                        task: entry.taskID, body: draft.wrappedValue)
                        }.labelStyle(.iconOnly).outbuildGlassButton(prominent: true).keyboardShortcut(.return, modifiers: .command)
                        .disabled(!workspace.canMutate || draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .outbuildReading().padding(.vertical, 16)
                .background(OutBuildTheme.windowCanvas)
                .overlay(alignment: .top) { Hairline() }
            }
        }
    }
}
