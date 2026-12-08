import SwiftUI

struct WorkView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case active = "Active"
        case completed = "Completed"
        case all = "All"

        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var filter: Filter = .active
    @State private var selectedTaskID: WorkItem.ID?

    private var filteredTasks: [WorkItem] {
        let base: [WorkItem]
        switch filter {
        case .active:
            base = workspace.sortedTasks.filter { $0.status != "COMPLETED" && $0.status != "CANCELLED" }
        case .completed:
            base = workspace.sortedTasks.filter { $0.status == "COMPLETED" }
        case .all:
            base = workspace.sortedTasks
        }

        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
                || ($0.owner?.localizedCaseInsensitiveContains(q) ?? false)
                || $0.status.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Filter", selection: $filter) {
                    ForEach(Filter.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 260)

                Spacer()

                Text("\(filteredTasks.count) work items")
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(OutBuildTheme.base)

            Divider().overlay(OutBuildTheme.hairline)

            if filteredTasks.isEmpty {
                ContentUnavailableView(
                    "No matching work",
                    systemImage: "list.bullet.rectangle",
                    description: Text("Try switching the filter or clearing your search.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(OutBuildTheme.canvas)
            } else {
                Table(filteredTasks, selection: $selectedTaskID) {
                    TableColumn("Work Item") { task in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.title)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            Text(task.id)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                    }
                    .width(min: 220, ideal: 360)

                    TableColumn("Owner") { task in
                        Text(task.owner ?? "Unassigned")
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(task.owner == nil ? .secondary : .primary)
                    }
                    .width(min: 100, ideal: 130)

                    TableColumn("Status") { task in
                        StatusPill.forStatus(task.status)
                    }
                    .width(min: 110, ideal: 130)
                }
                .onChange(of: selectedTaskID) { _, newValue in
                    if let id = newValue {
                        workspace.inspectorSelection = .work(id)
                    }
                }
            }
        }
        .background(OutBuildTheme.canvas)
    }
}
