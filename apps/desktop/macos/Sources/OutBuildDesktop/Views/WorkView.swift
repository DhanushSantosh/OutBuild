import SwiftUI

struct WorkView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case active = "Active"
        case completed = "Done"
        case all = "All"

        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var filter: Filter = .active

    private var tasks: [DetailedTask] {
        let base: [DetailedTask]
        switch filter {
        case .active:
            base = workspace.allTasks.filter { $0.status != "COMPLETED" && $0.status != "CANCELLED" }
        case .completed:
            base = workspace.allTasks.filter { $0.status == "COMPLETED" }
        case .all:
            base = workspace.allTasks
        }
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
                || ($0.owner?.localizedCaseInsensitiveContains(q) ?? false)
                || $0.declaredResources.contains(where: { $0.localizedCaseInsensitiveContains(q) })
        }
    }

    private var groupedSections: [(status: String, items: [DetailedTask])] {
        let order = ["IN_PROGRESS", "REVIEW", "BLOCKED", "OFFERED", "OPEN", "COMPLETED", "CANCELLED"]
        var buckets: [String: [DetailedTask]] = [:]
        for task in tasks {
            buckets[task.status.uppercased(), default: []].append(task)
        }
        var out: [(String, [DetailedTask])] = []
        for key in order {
            if let list = buckets.removeValue(forKey: key), !list.isEmpty {
                out.append((key, list))
            }
        }
        for (key, list) in buckets.sorted(by: { $0.key < $1.key }) {
            out.append((key, list))
        }
        return out
    }

    private var selectedTask: DetailedTask? {
        if let id = workspace.selectedTaskID, let found = tasks.first(where: { $0.id == id }) {
            return found
        }
        return tasks.first
    }

    var body: some View {
        HSplitView {
            listPane
                .frame(minWidth: 290, idealWidth: 360, maxWidth: 460)

            detailPane
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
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
                    count: { f in
                        switch f {
                        case .active:
                            return workspace.allTasks.filter { $0.status != "COMPLETED" && $0.status != "CANCELLED" }.count
                        case .completed:
                            return workspace.allTasks.filter { $0.status == "COMPLETED" }.count
                        case .all:
                            return workspace.allTasks.count
                        }
                    }
                )
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().overlay(OutBuildTheme.hairline)

            if tasks.isEmpty {
                ContentUnavailableView(
                    "No matching work",
                    systemImage: "checklist",
                    description: Text("Switch filter pills or clear search to see other tasks.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(groupedSections, id: \.status) { group in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(group.status.replacingOccurrences(of: "_", with: " "))
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .tracking(0.8)
                                        .foregroundStyle(.secondary)
                                    Text("\(group.items.count)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.bottom, 4)

                                ForEach(group.items) { task in
                                    taskRow(task, selected: selectedTask?.id == task.id)
                                }
                            }
                        }
                    }
                    .padding(10)
                }
                .outbuildScrollEdge()
            }
        }
        .background(OutBuildTheme.listCanvas)
    }

    private func taskRow(_ task: DetailedTask, selected: Bool) -> some View {
        Button {
            workspace.selectedTaskID = task.id
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: OutBuildTheme.statusIcon(task.status))
                    .font(.system(size: 13))
                    .foregroundStyle(OutBuildTheme.statusColor(task.status))
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 8) {
                        if let owner = task.owner {
                            Text(owner)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Unassigned")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }

                        if let firstScope = task.declaredResources.first {
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text(firstScope + (task.declaredResources.count > 1 ? " +\(task.declaredResources.count - 1)" : ""))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 4)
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
        if let task = selectedTask {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            StatusDotLabel(status: task.status)
                            if let risk = task.risk {
                                ScopeChip(text: risk, tint: risk == "ROUTINE" ? .secondary : OutBuildTheme.caution)
                            }
                            Spacer()
                            if let seq = task.updated_sequence ?? task.created_sequence {
                                Text("#\(seq)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(.tertiary)
                            }
                        }

                        Text(task.title)
                            .font(.system(size: 22, weight: .semibold))
                            .textSelection(.enabled)

                        Text(task.id)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    if !task.cleanSummary.isEmpty {
                        MarkdownDocumentView(source: task.cleanSummary, onCopy: workspace.copyToClipboard)
                    }

                    Divider().overlay(OutBuildTheme.hairline)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("DECLARED COORDINATION SCOPES")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .tracking(0.9)
                            .foregroundStyle(.secondary)

                        if task.declaredResources.isEmpty {
                            Text("No resource paths declared.")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.tertiary)
                        } else {
                            ChipFlowLayout(spacing: 6) {
                                ForEach(task.declaredResources, id: \.self) { path in
                                    ScopeChip(text: path, icon: "folder", tint: OutBuildTheme.signal)
                                }
                            }
                        }
                    }

                    Divider().overlay(OutBuildTheme.hairline)

                    VStack(spacing: 2) {
                        MetadataFieldRow(label: "Owner", value: task.owner ?? "Unassigned", monospaced: true)
                        if let branch = task.branch, !branch.isEmpty {
                            MetadataFieldRow(label: "Branch", value: branch, monospaced: true, onCopy: workspace.copyToClipboard)
                        }
                        if let lease = task.activeLeaseDate {
                            MetadataFieldRow(
                                label: "Lease Until",
                                value: "\(lease.formatted(date: .abbreviated, time: .shortened)) (\(OutBuildDates.relative(lease)))"
                            )
                        }
                        if let wt = task.worktree, !wt.isEmpty {
                            MetadataFieldRow(label: "Worktree", value: wt, monospaced: true, onCopy: workspace.copyToClipboard)
                        }
                        if let ref = task.external_ref, !ref.isEmpty {
                            MetadataFieldRow(label: "Linked Doc", value: ref, monospaced: true)
                        }
                        MetadataFieldRow(
                            label: "CLI Show",
                            value: "ob task show --id \(task.id)",
                            monospaced: true,
                            onCopy: workspace.copyToClipboard
                        )
                    }

                    HStack(spacing: 10) {
                        if let ref = task.external_ref, ref.hasPrefix("agc:document:") {
                            let docID = String(ref.dropFirst("agc:document:".count))
                            if workspace.documents[docID] != nil {
                                Button {
                                    workspace.jump(to: .document(docID))
                                } label: {
                                    Label("Open Linked Document", systemImage: "doc.text")
                                }
                                .outbuildGlassButton(prominent: false)
                            }
                        }
                        if let wt = task.worktree, FileManager.default.fileExists(atPath: wt) {
                            Button {
                                workspace.revealPathInFinder(wt)
                            } label: {
                                Label("Reveal Worktree", systemImage: "folder")
                            }
                            .outbuildGlassButton(prominent: false)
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
                "Select a work item",
                systemImage: "checklist",
                description: Text("Inspect task leases, declared scopes, and branch ownership.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(OutBuildTheme.readingCanvas)
        }
    }
}
