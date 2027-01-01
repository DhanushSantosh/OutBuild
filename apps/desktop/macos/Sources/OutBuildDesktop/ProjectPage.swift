import SwiftUI

/// One navigation order for the sidebar, toolbar, menu and command palette.
enum ProjectPage: String, Identifiable, CaseIterable {
    case overview = "Overview", mine = "My work", blockers = "Blockers", approvals = "Approvals"
    case tasks = "Tasks", documents = "Documents", decisions = "Contracts & decisions"
    case artifacts = "Artifacts", drafts = "Drafts", archive = "Archive search"
    case agents = "Agents", providers = "Providers", skills = "Skills", inbox = "Inbox", activity = "Activity"
    case settings = "Project settings", audit = "Audit & health"
    case agent = "OutBuild Agent"

    /// The sidebar, the menus and the toolbar's page menu. The other pages are
    /// tabs of one of these.
    static let destinations: [ProjectPage] = [
        .overview, .agent, .inbox, .approvals, .tasks, .documents, .agents, .activity, .settings
    ]

    /// The sidebar entry this page belongs to.
    var destination: ProjectPage {
        Self.destinations.first { $0.section == section } ?? .overview
    }

    var id: Self { self }
    var section: WorkspaceSection {
        switch self {
        case .overview: .overview
        case .mine, .blockers, .tasks, .archive: .work
        case .approvals: .approvals
        case .documents, .decisions, .artifacts, .drafts: .documents
        case .agents, .providers, .skills: .agents
        case .inbox: .inbox
        case .activity: .activity
        case .settings, .audit: .project
        case .agent: .agent
        }
    }

    var icon: String {
        switch self {
        case .mine: "person.crop.circle"
        case .blockers: "exclamationmark.octagon"
        case .archive: "archivebox"
        case .decisions: "doc.append"
        case .artifacts: "shippingbox"
        case .drafts: "square.and.pencil"
        case .providers: "building.2"
        case .skills: "book.closed"
        case .audit: "stethoscope"
        default: section.icon
        }
    }

    var shortcut: KeyEquivalent? {
        switch self {
        case .overview, .tasks, .documents, .agents, .inbox, .activity, .settings, .approvals: section.shortcutKey
        default: nil
        }
    }
}

/// The toolbar's main button for a page, which ⌘N also presses.
struct PageAction {
    let label: String
    let symbol: String
    let run: @MainActor (Workspace) -> Void

    static func sheet(_ label: String, _ symbol: String, _ sheet: WorkspaceSheet) -> PageAction {
        PageAction(label: label, symbol: symbol) { $0.activeSheet = sheet }
    }
}

extension ProjectPage {
    var action: PageAction? {
        switch self {
        case .overview, .tasks, .mine, .blockers: .sheet("New Task", "plus", .createTask)
        case .archive: PageAction(label: "Search Archive", symbol: "magnifyingglass") { $0.openGlobalSearch(.currentView) }
        case .inbox: .sheet("Compose Message", "square.and.pencil", .composeMessage())
        case .documents: .sheet("New Document", "doc.badge.plus", .createDocument)
        case .decisions: .sheet("Record Decision", "doc.append", .createDocument)
        case .artifacts: PageAction(label: "Add Artifact", symbol: "paperclip") { $0.addArtifactFromPanel() }
        case .drafts: .sheet("New Draft", "square.and.pencil", .saveDraft())
        case .agents: .sheet("Invite Agent", "person.badge.plus", .inviteAgent)
        case .skills: PageAction(label: "Install Skills", symbol: "square.and.arrow.down") { workspace in
            Task { await workspace.installSkills() }
        }
        case .providers: .sheet("Add Provider", "plus", .addProvider)
        case .approvals: .sheet("Request Approval", "plus.circle", .requestApproval)
        case .settings, .audit: PageAction(label: "Run Doctor", symbol: "stethoscope") { $0.jump(to: .runDoctor) }
        case .agent: PageAction(label: "New Chat", symbol: "square.and.pencil") { $0.agent.newChat() }
        case .activity: nil
        }
    }
}

extension Workspace {
    var page: ProjectPage {
        switch section {
        case .overview: .overview
        case .work:
            switch workFilter {
            case .mine: .mine
            case .blocked: .blockers
            case .archived: .archive
            default: .tasks
            }
        case .documents:
            switch documentMode {
            case .docs: .documents
            case .decisions: .decisions
            case .artifacts: .artifacts
            case .drafts: .drafts
            }
        case .agents:
            switch teamTab {
            case .providers: .providers
            case .skills: .skills
            default: .agents
            }
        case .project: projectTab == .doctor ? .audit : .settings
        case .approvals: .approvals
        case .activity: .activity
        case .inbox: .inbox
        case .agent: .agent
        }
    }
}
