import SwiftUI

/// Checks for a CLI release and installs the exact one that was shown.
@MainActor
final class CLIUpdate: ObservableObject {
    enum Phase: Equatable {
        case idle
        case checking
        case current(CLIRelease)
        case available(CLIRelease)
        case installing(CLIRelease)
        case installed(CLIRelease)
        case failed(String)
    }

    @Published private(set) var phase = Phase.idle
    private let executable: URL

    init(executable: URL = OutBuildClient.installedCLI) { self.executable = executable }

    var isBusy: Bool {
        switch phase {
        case .checking, .installing: true
        default: false
        }
    }

    func check(channel: String) async {
        guard !isBusy else { return }
        phase = .checking
        do {
            let release = try await OutBuildSystemClient.checkForUpdate(channel: channel, executable: executable)
            phase = release.update_available ? .available(release) : .current(release)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func install() async {
        guard case .available(let release) = phase else { return }
        phase = .installing(release)
        do {
            try await OutBuildSystemClient.installUpdate(release, executable: executable)
            phase = .installed(release)
        } catch {
            phase = .failed("The update was not installed. \(error.localizedDescription)")
        }
    }

    /// A result for one channel says nothing about another.
    func reset() { if !isBusy { phase = .idle } }
}

/// The Updates and Projects sections in App Settings.
struct CLIUpdateSections: View {
    @StateObject private var update = CLIUpdate()
    @State private var channel = "stable"
    @State private var confirming = false
    @State private var upgrading = false
    let onInstalled: () -> Void

    var body: some View {
        Section("Updates") {
            Picker("Release channel", selection: $channel) {
                Text("Stable").tag("stable")
                Text("Preview").tag("preview")
            }
            .disabled(update.isBusy)
            .onChange(of: channel) { update.reset() }
            HStack {
                status
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                action
            }
            .confirmationDialog(confirmationTitle, isPresented: $confirming) {
                Button("Install Update") {
                    Task {
                        await update.install()
                        if case .installed = update.phase { onInstalled() }
                    }
                }
            } message: {
                Text("OutBuild checks the release's signature, then replaces the CLI. It keeps the current one as a backup. Your projects are upgraded in a separate step.")
            }
        }
        Section("Projects") {
            HStack {
                Text("Bring every project on this Mac up to the installed CLI.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Upgrade Projects…") { upgrading = true }
                    .disabled(update.isBusy)
                    .sheet(isPresented: $upgrading) { UpgradeProjectsSheet() }
            }
        }
    }

    private var confirmationTitle: String {
        if case .available(let release) = update.phase { return "Install OutBuild CLI \(release.latest)?" }
        return "Install the update?"
    }

    @ViewBuilder private var status: some View {
        switch update.phase {
        case .idle: Text("Look for a newer CLI release.")
        case .checking: Text("Checking…")
        case .current(let release): Text("You have the latest \(release.channel) release.")
        case .available(let release): Text("\(release.latest) is available. You have \(release.current).")
        case .installing(let release): Text("Installing \(release.latest)…")
        case .installed(let release): Text("Installed \(release.latest). Upgrade your projects next.")
        case .failed(let message): Text(message).textSelection(.enabled)
        }
    }

    @ViewBuilder private var action: some View {
        switch update.phase {
        case .checking, .installing: ProgressView().controlSize(.small)
        case .available: Button("Install Update…") { confirming = true }
        default: Button("Check for Update") { Task { await update.check(channel: channel) } }
        }
    }
}

/// Upgrades the projects it listed, one at a time.
@MainActor
final class ProjectUpgrades: ObservableObject {
    enum State: Equatable {
        case current
        /// `changed`: this plan replaced one that was already approved.
        case pending(ProjectUpgradePlan, changed: Bool = false)
        case upgrading
        case upgraded
        case failed(String)
    }

    struct Row: Identifiable, Equatable {
        let project: URL
        var state: State
        var id: String { project.path }
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var loading = true
    @Published private(set) var running = false
    @Published private(set) var problem: String?
    private let executable: URL

    init(executable: URL = OutBuildClient.installedCLI) { self.executable = executable }

    var pendingCount: Int {
        rows.filter { if case .pending = $0.state { true } else { false } }.count
    }

    func load() async {
        guard !running else { return }
        loading = true
        problem = nil
        defer { loading = false }
        guard let result = await OutBuildSystemClient.fetchGlobalProfiles(executable: executable) else {
            problem = "OutBuild could not list the projects on this Mac."
            return
        }
        let folders = Set((result.profiles ?? [:]).values.map {
            URL(fileURLWithPath: $0.project_root, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        })
        var found: [Row] = []
        for project in folders.sorted(by: { $0.path < $1.path })
        where OutBuildSystemClient.inspectPassiveConfig(at: project).hasConfig {
            do {
                let plan = try await OutBuildSystemClient.upgradePlan(for: project, executable: executable)
                found.append(Row(project: project, state: plan.isPending ? .pending(plan) : .current))
            } catch {
                found.append(Row(project: project, state: .failed(error.localizedDescription)))
            }
        }
        rows = found
    }

    /// One project's failure does not stop the others. A project whose plan
    /// changed since it was shown is left alone, and shows the new plan.
    func upgrade() async {
        guard !running, !loading else { return }
        running = true
        defer { running = false }
        for index in rows.indices {
            guard case .pending(let plan, _) = rows[index].state else { continue }
            rows[index].state = .upgrading
            do {
                try await OutBuildSystemClient.upgradeProject(at: rows[index].project, plan: plan, executable: executable)
                rows[index].state = .upgraded
            } catch let failure as OutBuildClient.Failure where failure.code == "UPGRADE_PLAN_CHANGED" {
                rows[index].state = await reviewAgain(rows[index].project)
            } catch {
                rows[index].state = .failed(error.localizedDescription)
            }
        }
    }

    private func reviewAgain(_ project: URL) async -> State {
        do {
            let plan = try await OutBuildSystemClient.upgradePlan(for: project, executable: executable)
            return plan.isPending ? .pending(plan, changed: true) : .current
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

struct UpgradeProjectsSheet: View {
    @StateObject private var upgrades = ProjectUpgrades()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Upgrade Projects", subtitle: "Bring each project's OutBuild files up to the installed CLI. Each one is backed up first.")
            Group {
                if upgrades.loading {
                    ProgressView("Checking projects…")
                } else if let problem = upgrades.problem {
                    ContentUnavailableView("Projects Unavailable", systemImage: "folder.badge.questionmark", description: Text(problem))
                } else if upgrades.rows.isEmpty {
                    ContentUnavailableView("No Projects", systemImage: "folder", description: Text("This Mac has no OutBuild projects."))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(upgrades.rows) { row in
                                rowView(row)
                                Hairline().padding(.leading, OutBuildMetrics.sheet)
                            }
                        }
                    }
                    .outbuildScrollEdge()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button(upgrades.pendingCount > 0 ? "Cancel" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(upgrades.running)
                Spacer()
                if upgrades.running { ProgressView().controlSize(.small) }
                if upgrades.pendingCount > 0 || upgrades.running {
                    Button(upgradeLabel) { Task { await upgrades.upgrade() } }
                        .outbuildGlassButton(prominent: true)
                        .keyboardShortcut(.defaultAction)
                        .disabled(upgrades.running || upgrades.loading)
                }
            }
            .padding(.horizontal, OutBuildMetrics.sheet)
            .padding(.vertical, 14)
        }
        .frame(width: 520, height: 420)
        .interactiveDismissDisabled(upgrades.running)
        .task { await upgrades.load() }
    }

    private var upgradeLabel: String {
        if upgrades.running { return "Upgrading…" }
        return upgrades.pendingCount == 1 ? "Upgrade 1 Project" : "Upgrade \(upgrades.pendingCount) Projects"
    }

    private func rowView(_ row: ProjectUpgrades.Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.project.lastPathComponent).font(.headline)
                Text(row.project.path)
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(row.project.path)
                if case .failed(let message) = row.state {
                    Text(message).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                if case .pending(let plan, _) = row.state {
                    ForEach(Array(plan.changes.enumerated()), id: \.offset) { _, change in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(change.automatic ? change.title : "\(change.title) (needs your approval)")
                            Text(change.detail).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle).help(change.detail)
                        }
                        .font(.system(size: 11.5))
                        .padding(.top, 5)
                    }
                }
            }
            Spacer(minLength: 12)
            Text(label(row.state)).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, OutBuildMetrics.sheet)
        .padding(.vertical, 10)
    }

    private func label(_ state: ProjectUpgrades.State) -> String {
        switch state {
        case .current: "Up to date"
        case .pending(_, changed: true): "Changed, review again"
        case .pending(let plan, _): plan.interrupted ? "Unfinished upgrade" : "\(plan.changes.count) \(plan.changes.count == 1 ? "change" : "changes")"
        case .upgrading: "Upgrading…"
        case .upgraded: "Upgraded"
        case .failed: "Failed"
        }
    }
}
