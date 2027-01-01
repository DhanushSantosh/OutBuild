import SwiftUI

/// Linear & Things 3 inspired spacious full-width task canvas. A task opens in
/// place of the list; the toolbar's back and forward are the only navigation,
/// so there is no NavigationStack (it would add a second, title-bar back button).
/// and full 14-command task & lease lifecycle parity.
struct WorkView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case active = "Active"
        case mine = "Mine"
        case blocked = "Blocked"
        case all = "All"
        case archived = "Archived"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    private var filter: Filter { workspace.workFilter }
    @State private var offerSheetTaskID: String?
    @State private var handoffSheetTaskID: String?
    @State private var reviewSheetTaskID: String?
    @State private var takeSheetTaskID: String?

    private var filteredTasks: [DetailedTask] {
        let base: [DetailedTask]
        switch filter {
        case .active:
            base = workspace.allTasks.filter { !$0.isArchived && $0.status != "COMPLETED" && $0.status != "CANCELLED" }
        case .mine:
            base = workspace.allTasks.filter { !$0.isArchived && $0.owner == workspace.currentActor }
        case .blocked:
            base = workspace.allTasks.filter { $0.status == "BLOCKED" }
        case .all:
            base = workspace.allTasks.filter { !$0.isArchived }
        case .archived:
            base = workspace.allTasks.filter(\.isArchived)
        }
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
                || ($0.owner ?? "").localizedCaseInsensitiveContains(q)
                || ($0.branch ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    private var groupedTasks: [(title: String, status: String, tasks: [DetailedTask])] {
        let order: [(String, String, [String])] = [
            ("In Progress", "IN_PROGRESS", ["IN_PROGRESS", "CLAIMED"]),
            ("In Review", "IN_REVIEW", ["IN_REVIEW", "REVIEW"]),
            ("Blocked", "BLOCKED", ["BLOCKED"]),
            ("Open", "OPEN", ["OPEN", "OFFERED"]),
            ("Completed", "COMPLETED", ["COMPLETED", "CANCELLED"])
        ]
        var groups: [(String, String, [DetailedTask])] = []
        var claimedIDs = Set<String>()
        for (label, repStatus, statuses) in order {
            let bucket = filteredTasks.filter { statuses.contains($0.status.uppercased()) }
            if !bucket.isEmpty {
                groups.append((label, repStatus, bucket))
                bucket.forEach { claimedIDs.insert($0.id) }
            }
        }
        let remaining = filteredTasks.filter { !claimedIDs.contains($0.id) }
        if !remaining.isEmpty {
            groups.append(("Other", "OPEN", remaining))
        }
        return groups
    }

    var body: some View {
        Group {
            if let taskID = workspace.workPath.last {
                taskDetail(taskID)
            } else {
                VStack(spacing: 0) {
                    PageHeading(workspace.page.rawValue, "Follow tasks from assignment through review.")
                    // Clean Linear-style header bar
                    HStack(spacing: 12) {
                        QuietFilterTabs(
                            options: Filter.allCases,
                            selection: $workspace.workFilter,
                            label: \.rawValue,
                            count: {
                                switch $0 {
                                case .active: return workspace.allTasks.filter { !$0.isArchived && $0.status != "COMPLETED" && $0.status != "CANCELLED" }.count
                                case .mine: return workspace.allTasks.filter { !$0.isArchived && $0.owner == workspace.currentActor }.count
                                case .blocked: return workspace.allTasks.filter { $0.status == "BLOCKED" }.count
                                case .all: return workspace.allTasks.filter { !$0.isArchived }.count
                                case .archived: return workspace.allTasks.filter(\.isArchived).count
                                }
                            }
                        )
                        Spacer()
                        Button {
                            workspace.activeSheet = .lockWorktree
                        } label: {
                            Label("Lock Worktree", systemImage: "lock")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    .outbuildBar()

                    if filteredTasks.isEmpty {
                        ContentUnavailableView(
                            "No Tasks",
                            systemImage: "checklist",
                            description: Text("Create a governed task with ⌘N or adjust the current filter.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(groupedTasks, id: \.title) { group in
                                    GroupHeaderRow(
                                        title: group.title,
                                        count: group.tasks.count,
                                        symbol: OutBuildTheme.statusSymbol(group.status),
                                        tint: OutBuildTheme.statusColor(group.status)
                                    )

                                    ForEach(group.tasks) { task in
                                        taskRow(task)
                                        Hairline().padding(.leading, OutBuildMetrics.gutter)
                                    }
                                }
                            }
                            .padding(.bottom, OutBuildMetrics.gutter)
                        }
                        .outbuildScrollEdge()
                    }
                }
                .background(OutBuildTheme.windowCanvas)
            }
        }
        .onChange(of: workspace.pendingTaskNavigation, initial: true) {
            if let taskID = workspace.consumeTaskNavigation() {
                workspace.workPath = [taskID]
            }
        }
        .sheet(item: Binding(
            get: { offerSheetTaskID.map(StringWrapper.init) },
            set: { offerSheetTaskID = $0?.value }
        )) { wrap in
            TaskOfferSheet(workspace: workspace, taskID: wrap.value)
        }
        .sheet(item: Binding(
            get: { handoffSheetTaskID.map(StringWrapper.init) },
            set: { handoffSheetTaskID = $0?.value }
        )) { wrap in
            TaskHandoffSheet(workspace: workspace, taskID: wrap.value)
        }
        .sheet(item: Binding(
            get: { reviewSheetTaskID.map(StringWrapper.init) },
            set: { reviewSheetTaskID = $0?.value }
        )) { wrap in
            TaskReviewSheet(workspace: workspace, taskID: wrap.value)
        }
        .sheet(item: Binding(
            get: { takeSheetTaskID.map(StringWrapper.init) },
            set: { takeSheetTaskID = $0?.value }
        )) { wrap in
            TaskTakeSheet(workspace: workspace, taskID: wrap.value)
        }
    }

    @ViewBuilder
    private func taskDetail(_ taskID: String) -> some View {
        if let task = workspace.allTasks.first(where: { $0.id == taskID }) {
            TaskDetailView(
                workspace: workspace,
                task: task,
                onOffer: { offerSheetTaskID = task.id },
                onHandoff: { handoffSheetTaskID = task.id },
                onReview: { reviewSheetTaskID = task.id },
                onTake: { takeSheetTaskID = task.id }
            )
        } else if workspace.hydratingDetails {
            ProgressView("Loading task…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("Task unavailable", systemImage: "checklist")
            } actions: {
                Button("All Work") { workspace.workPath = [] }
            }
        }
    }

    private func taskRow(_ task: DetailedTask) -> some View {
        let selected = workspace.selectedTaskID == task.id
        return Button {
            workspace.openTaskDetail(task.id)
        } label: {
            HStack(spacing: 12) {
                StatusGlyph(status: task.status)
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text([task.id, task.branch].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  "))
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let owner = task.owner { ProviderMark(actor: owner) }
                VStack(alignment: .trailing, spacing: 3) {
                    Text(task.owner ?? "Unassigned")
                    Text(OutBuildDates.shortStamp(task.updatedDate)).font(.caption)
                }.foregroundStyle(.secondary)
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(.horizontal, OutBuildMetrics.gutter).padding(.vertical, 12)
            .background(selected ? OutBuildTheme.selectionFill : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            taskContextMenu(task)
        }
    }

    @ViewBuilder
    private func taskContextMenu(_ task: DetailedTask) -> some View {
        Button("Open Details") {
            workspace.openTaskDetail(task.id)
        }
        Button("Inspect Metadata") {
            workspace.selectedTaskID = task.id
            workspace.showInspector = true
        }
        Divider()
        Button("Take…") { takeSheetTaskID = task.id }
            .disabled(!task.canTake())
        if task.status == "CLAIMED" {
            Button("Start") { Task { _ = await workspace.transitionTask(id: task.id, verb: "start") } }
        }
        Button("Renew Lease") { Task { _ = await workspace.renewTask(id: task.id, progress: "Active progress") } }
        Button("Submit for Review…") { reviewSheetTaskID = task.id }
        Button("Mark Complete") { Task { _ = await workspace.transitionTask(id: task.id, verb: "complete") } }
        Divider()
        Button("Offer to Agent…") { offerSheetTaskID = task.id }
        Button("Handoff…") { handoffSheetTaskID = task.id }
        if task.handoff_to == workspace.currentActor {
            Button("Accept Handoff") { Task { _ = await workspace.handoffTask(id: task.id, to: "", summary: "", accept: true) } }
        }
        Button("Post Update…") { workspace.activeSheet = .composeMessage(replyTo: task.owner, taskID: task.id) }
        Divider()
        Button("Block") { Task { _ = await workspace.transitionTask(id: task.id, verb: "block") } }
        Button("Release") { Task { _ = await workspace.transitionTask(id: task.id, verb: "release") } }
            .disabled(!task.canRelease)
        Button("Takeover Lease") { Task { _ = await workspace.transitionTask(id: task.id, verb: "takeover") } }
        Button("Cancel Task", role: .destructive) { Task { _ = await workspace.transitionTask(id: task.id, verb: "cancel") } }
    }
}

// MARK: - Linear-Style Focused Task Detail Canvas

private struct TaskDetailView: View {
    @ObservedObject var workspace: Workspace
    let task: DetailedTask
    let onOffer: () -> Void
    let onHandoff: () -> Void
    let onReview: () -> Void
    let onTake: () -> Void

    @State private var note = ""

    private var hasContext: Bool {
        task.owner != nil || !task.declaredResources.isEmpty || !discussion.isEmpty
    }

    private var discussion: [InboxEntry] {
        workspace.allInboxEntries.filter { $0.taskID == task.id && $0.target != .review(id: task.id) }
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    Hairline()
                    if geo.size.width >= OutBuildMetrics.twoColumns, hasContext {
                        HStack(alignment: .top, spacing: OutBuildMetrics.gutter * 2) {
                            VStack(alignment: .leading, spacing: 22) { summary; Hairline(); update }
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            VStack(alignment: .leading, spacing: 22) { context }
                                .frame(width: max(280, geo.size.width * 0.32), alignment: .topLeading)
                        }
                    } else {
                        summary
                        context
                        Hairline()
                        update
                    }
                }
                .padding(OutBuildMetrics.gutter)
            }
            .outbuildScrollEdge()
        }
        .background(OutBuildTheme.editorialCanvas)
        .onAppear { workspace.selectedTaskID = task.id }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StatusGlyph(status: task.status, size: 13)
                Text(task.id)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(task.owner ?? "Unassigned")
                    .font(.system(size: 12.5, weight: .medium))
                if let branch = task.branch, !branch.isEmpty {
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(branch)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if task.status == "BLOCKED" {
                    AskAgentButton(workspace, about: .task(task))
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(OutBuildTheme.signal)
                }
                Button {
                    workspace.showInspector.toggle()
                } label: {
                    Label("Scope & Lease", systemImage: "sidebar.right")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            Text(task.title)
                .font(.largeTitle.bold())
                .textSelection(.enabled)
        }
    }

    @ViewBuilder private var summary: some View {
        if task.cleanSummary.isEmpty {
            Text("No summary recorded for this task.")
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
        } else {
            MarkdownDocumentView(markdown: task.cleanSummary) { code in
                workspace.copyToClipboard(code, label: "code")
            }
        }
    }

    @ViewBuilder private var context: some View {
        if let owner = task.owner {
            Button { workspace.jump(to: .agent(owner)) } label: {
                HStack { ProviderMark(actor: owner); Text("View \(owner)’s work") }
            }.buttonStyle(.plain).foregroundStyle(OutBuildTheme.signal)
        }
        let linked = discussion
        if !linked.isEmpty {
            Text("Inbox discussion").font(.headline)
            ForEach(linked) { entry in
                Button { workspace.jump(to: .inbox(entry.id)) } label: {
                    HStack { ProviderMark(actor: entry.sender); Text(entry.title); Spacer(); Text(entry.sender).foregroundStyle(.secondary) }
                }.buttonStyle(.plain)
            }
        }

        if !task.declaredResources.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Declared Resources")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                ForEach(task.declaredResources, id: \.self) { res in
                    Text(res)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.85))
                        .textSelection(.enabled)
                }
            }
            .padding(.top, 4)
        }
    }

    private var update: some View {
        // Clean transition controls
        VStack(alignment: .leading, spacing: 10) {
            Text("Update Task")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.secondary)

            TextField("Optional transition summary or progress note…", text: $note)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 480)

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                Button("Take…", action: onTake)
                    .disabled(!task.canTake())
                    .help("Hold this task and start it")
                if task.status == "CLAIMED" { Button("Start") { run("start") } }
                Button("Renew") { Task { _ = await workspace.renewTask(id: task.id, progress: note) } }
                Button("Review…", action: onReview)
                Button("Complete") { run("complete") }
                    .outbuildGlassButton(prominent: true)

                Menu("More") {
                    Button("Offer to Principal…", action: onOffer)
                    Button("Handoff…", action: onHandoff)
                    if task.handoff_to == workspace.currentActor {
                        Button("Accept Handoff") { Task { _ = await workspace.handoffTask(id: task.id, to: "", summary: note, accept: true) } }
                    }
                    Button("Post Message…") { workspace.activeSheet = .composeMessage(replyTo: task.owner, taskID: task.id) }
                    Divider()
                    Button("Block") { run("block") }
                    Button("Release") { run("release") }
                        .disabled(!task.canRelease)
                    Button("Takeover Lease") { run("takeover") }
                    Button("Cancel Task", role: .destructive) { run("cancel") }
                }
                .fixedSize()
            }
                .padding(.vertical, 6)
            }
            .disabled(!workspace.canMutate || task.isArchived || ["CANCELLED", "COMPLETED"].contains(task.status))
        }
    }

    private func run(_ verb: String) {
        let s = note.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            if await workspace.transitionTask(id: task.id, verb: verb, summary: s.isEmpty ? nil : s) {
                note = ""
            }
        }
    }
}

private struct StringWrapper: Identifiable {
    let value: String
    var id: String { value }
}

private struct TaskOfferSheet: View {
    @ObservedObject var workspace: Workspace
    let taskID: String
    @Environment(\.dismiss) private var dismiss
    @State private var target = ""

    var body: some View {
        VStack(spacing: 14) {
            Text("Offer Task \(taskID)")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker("Recipient", selection: $target) {
                ForEach(workspace.allAgents) { Text($0.displayLabel).tag($0.id) }
            }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Send Offer") {
                    Task {
                        if await workspace.offerTask(id: taskID, to: target) { dismiss() }
                    }
                }
                .outbuildGlassButton(prominent: true)
                .disabled(target.isEmpty)
            }
        }
        .padding(OutBuildMetrics.sheet)
        .frame(width: 380)
        .onAppear { target = workspace.allAgents.first?.id ?? "" }
    }
}

private struct TaskTakeSheet: View {
    @ObservedObject var workspace: Workspace
    let taskID: String
    @Environment(\.dismiss) private var dismiss
    @State private var duration = "4h"
    @State private var worktree = ""

    var body: some View {
        VStack(spacing: 14) {
            Text("Take \(taskID)")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker("Hold for", selection: $duration) {
                Text("1 hour").tag("1h")
                Text("4 hours").tag("4h")
                Text("8 hours").tag("8h")
                Text("24 hours").tag("24h")
            }
            TextField("Worktree path (optional)", text: $worktree)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Take") {
                    Task {
                        if await workspace.takeTask(
                            id: taskID, duration: duration, worktree: worktree.trimmingCharacters(in: .whitespaces)
                        ) { dismiss() }
                    }
                }
                .outbuildGlassButton(prominent: true)
                .disabled(!workspace.canMutate)
            }
        }
        .padding(OutBuildMetrics.sheet)
        .frame(width: 380)
    }
}

/// Sends a task for review. task review requires a named reviewer (R7), so
/// this always passes one.
private struct TaskReviewSheet: View {
    @ObservedObject var workspace: Workspace
    let taskID: String
    @Environment(\.dismiss) private var dismiss
    @State private var reviewer = ""
    @State private var summary = ""

    private var candidates: [DetailedAgent] {
        guard let task = workspace.allTasks.first(where: { $0.id == taskID }) else { return [] }
        return workspace.reviewCandidates(for: task)
    }

    var body: some View {
        VStack(spacing: 14) {
            Text("Send \(taskID) for Review")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker("Reviewer", selection: $reviewer) {
                ForEach(candidates) { agent in
                    Text(agent.role.map { "\(agent.displayLabel) (\($0.lowercased()))" } ?? agent.displayLabel).tag(agent.id)
                }
            }
            Text("High-risk tasks, and projects that require review, need an owner or orchestrator.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            TextField("What is ready for review", text: $summary)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Send for Review") {
                    Task {
                        if await workspace.reviewTask(id: taskID, reviewer: reviewer, summary: summary) { dismiss() }
                    }
                }
                .outbuildGlassButton(prominent: true)
                .disabled(reviewer.isEmpty)
            }
        }
        .padding(OutBuildMetrics.sheet)
        .frame(width: 420)
        .onAppear { reviewer = candidates.first?.id ?? "" }
    }
}

private struct TaskHandoffSheet: View {
    @ObservedObject var workspace: Workspace
    let taskID: String
    @Environment(\.dismiss) private var dismiss
    @State private var target = ""
    @State private var summary = ""

    var body: some View {
        VStack(spacing: 14) {
            Text("Handoff Task \(taskID)")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker("Handoff To", selection: $target) {
                ForEach(workspace.allAgents) { Text($0.displayLabel).tag($0.id) }
            }
            TextField("Handoff summary", text: $summary)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Handoff") {
                    Task {
                        if await workspace.handoffTask(id: taskID, to: target, summary: summary) { dismiss() }
                    }
                }
                .outbuildGlassButton(prominent: true)
                .disabled(target.isEmpty)
            }
        }
        .padding(OutBuildMetrics.sheet)
        .frame(width: 400)
        .onAppear { target = workspace.allAgents.first?.id ?? "" }
    }
}
