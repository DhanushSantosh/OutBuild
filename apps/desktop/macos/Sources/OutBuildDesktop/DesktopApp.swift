import SwiftUI

@main
struct DesktopApp: App {
    var body: some Scene {
        WindowGroup("OutBuild") {
            WorkspaceView()
                .frame(minWidth: 760, minHeight: 470)
        }
        .defaultSize(width: 1000, height: 650)
    }
}

struct WorkspaceView: View {
    enum Section: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case actions = "Actions"
        case work = "Work"
        case approvals = "Approvals"
        case history = "History"

        var id: Self { self }
        var icon: String {
            switch self {
            case .overview: return "rectangle.3.group"
            case .actions: return "tray"
            case .work: return "list.bullet.rectangle"
            case .approvals: return "checkmark.shield"
            case .history: return "clock.arrow.circlepath"
            }
        }
    }

    @StateObject private var workspace = Workspace()
    @State private var selection: Section? = .overview

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.icon).tag(section)
            }
            .navigationSplitViewColumnWidth(min: 145, ideal: 175)
        } detail: {
            Group {
                if let status = workspace.status {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(status.acting_as.actor, systemImage: "person.crop.circle")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let error = workspace.error { Text(error).foregroundStyle(.red) }
                        if let notice = workspace.notice { Text(notice).foregroundStyle(.secondary) }
                        detail(status)
                    }
                    .padding()
                } else {
                    VStack(spacing: 10) {
                        if workspace.busy { ProgressView("Opening project…") }
                        else {
                            Label("Open an OutBuild project", systemImage: "folder")
                                .font(.title2)
                            if let error = workspace.error {
                                Text(error).foregroundStyle(.red).multilineTextAlignment(.center)
                            }
                            Button("Open Project…") { workspace.chooseProject() }
                        }
                    }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(workspace.project?.lastPathComponent ?? "OutBuild")
            .toolbar {
                ToolbarItemGroup {
                    Button { workspace.chooseProject() } label: {
                        Label("Open Project", systemImage: "folder")
                    }.keyboardShortcut("o")
                    Button { Task { await workspace.refresh() } } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }.keyboardShortcut("r").disabled(workspace.project == nil)
                }
            }
            .task {
                if let directory = ProcessInfo.processInfo.environment["OUTBUILD_DESKTOP_PROJECT"],
                   workspace.project == nil {
                    await workspace.open(URL(fileURLWithPath: directory, isDirectory: true))
                }
            }
        }
    }

    @ViewBuilder
    private func detail(_ status: ProjectStatus) -> some View {
        switch selection ?? .overview {
        case .overview:
            Form {
                Picker("Profile", selection: Binding(
                    get: { workspace.selectedProfile?.id ?? "" },
                    set: { id in Task { await workspace.selectProfile(id) } }
                )) {
                    Text("Read-only · default identity").tag("")
                    ForEach(workspace.profiles) { profile in Text(profile.actor).tag(profile.id) }
                }.disabled(workspace.busy)
                LabeledContent("Connection", value: status.integrity.connectivity)
                LabeledContent("Events in view", value: String(status.integrity.event_count))
                LabeledContent("Agents", value: String(status.agents.count))
            }.formStyle(.grouped)
        case .actions:
            if workspace.actions.isEmpty {
                Text("No unresolved actions for this identity.").foregroundStyle(.secondary)
                Spacer()
            } else {
                List(workspace.actions.keys.sorted(), id: \.self) { id in
                    if let action = workspace.actions[id] {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(action.subject)
                                Text("\(action.from) · \(action.status)").foregroundStyle(.secondary)
                            }
                            Spacer()
                            if action.status == "PENDING" {
                                Button("Acknowledge as \(status.acting_as.actor)") {
                                    Task { await workspace.acknowledge(id) }
                                }.disabled(!workspace.canAcknowledge)
                            }
                        }
                    }
                }
            }
        case .work:
            List(status.tasks.values.filter {
                !$0.archived && $0.status != "COMPLETED" && $0.status != "CANCELLED"
            }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { task in
                VStack(alignment: .leading) {
                    Text(task.title)
                    Text("\(task.owner ?? "Unassigned") · \(task.status)").foregroundStyle(.secondary)
                }
            }
        case .approvals:
            let pending = status.approvals.values.filter { $0.status == "PENDING" }.sorted { $0.id < $1.id }
            if pending.isEmpty {
                Text("No pending approvals.").foregroundStyle(.secondary)
                Spacer()
            } else {
                List(pending) { approval in
                    LabeledContent(approval.action, value: approval.tier)
                }
            }
        case .history:
            Button("Verify Signed History") { Task { await workspace.verify() } }
                .disabled(workspace.busy)
            if let result = workspace.verification {
                Text(result.verified ? "Verified \(result.events) events" : "History could not be verified.")
                Text(result.head).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
            Spacer()
        }
    }
}
