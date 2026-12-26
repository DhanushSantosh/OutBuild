import SwiftUI

/// One navigation order for the sidebar, toolbar, menu and command palette.
enum ProjectPage: String, Identifiable, CaseIterable {
    case overview = "Overview", mine = "My work", blockers = "Blockers", approvals = "Approvals"
    case tasks = "Tasks", documents = "Documents", decisions = "Contracts & decisions"
    case artifacts = "Artifacts", drafts = "Drafts", archive = "Archive search"
    case agents = "Agents", providers = "Providers", skills = "Skills", inbox = "Inbox", activity = "Activity"
    case settings = "Project settings", audit = "Audit & health"

    struct Hub: Identifiable {
        let id: String
        let pages: [ProjectPage]
    }

    static let hubs = [
        Hub(id: "Command", pages: [.overview, .mine, .blockers, .approvals]),
        Hub(id: "Work", pages: [.tasks, .documents, .decisions, .artifacts, .drafts, .archive]),
        Hub(id: "Team", pages: [.agents, .providers, .skills]),
        Hub(id: "Relay", pages: [.inbox, .activity]),
        Hub(id: "Project", pages: [.settings, .audit])
    ]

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
        }
    }
}
