import SwiftUI

/// The per-project checklist (RFC 0055). Items tick from real state, so it does
/// not matter how something was done. It explains and points, and never acts.
enum GuideStep: String, CaseIterable, Identifiable {
    case passphrase, invite, join, task, message, approval, history

    var id: Self { self }

    var title: String {
        switch self {
        case .passphrase: "Set a passphrase"
        case .invite: "Invite an agent"
        case .join: "See the agent join"
        case .task: "Create a task"
        case .message: "Answer a message"
        case .approval: "Decide an approval"
        case .history: "Check the history"
        }
    }

    var reason: String {
        switch self {
        case .passphrase: "Approvals are signed with a key that only your passphrase unlocks."
        case .invite: "An agent joins with an invitation that works once. You choose its role."
        case .join: "Run the invitation line in the agent's terminal, then start the agent. It becomes active by itself."
        case .task: "A task says what to do and which files it covers, so agents don't collide."
        case .message: "Agents ask questions and report in the Inbox. What needs you comes first."
        case .approval: "Agents ask before risky steps. You approve with your passphrase, or reject."
        case .history: "Every change is signed. A check proves that nothing was altered."
        }
    }

    var page: ProjectPage {
        switch self {
        case .passphrase, .invite, .join: .agents
        case .task: .tasks
        case .message: .inbox
        case .approval: .approvals
        case .history: .audit
        }
    }
}

/// The controls the guide can point at.
enum GuideSpot: Equatable {
    case create
    case ownerActions
    case newcomer(String)
    case approval(String)
    case verify
}

struct GuideFacts: Equatable {
    var hasPassphrase = false
    var hasInvited = false
    var hasActiveAgent = false
    var hasTask = false
    var hasAnswered = false
    var hasDecided = false
    var hasCheckedHistory = false

    init() {}

    init(owner: String, agents: [DetailedAgent], grants: [AgentGrant], tasks: [DetailedTask],
         messages: [InboxMessage], approvals: [DetailedApproval], checkedHistory: Bool) {
        let others = agents.filter { $0.id != owner && !$0.isHuman }
        hasPassphrase = agents.first { $0.id == owner }?.elevated_key_fingerprint?.isEmpty == false
        hasInvited = !grants.isEmpty || !others.isEmpty
        hasActiveAgent = others.contains { $0.status == "ACTIVE" }
        hasTask = !tasks.isEmpty
        hasAnswered = messages.contains { message in
            message.from == owner || message.recipientList.contains {
                $0.principal == owner && ["ACCEPTED", "COMPLETED", "REJECTED", "RESOLVED"].contains($0.status)
            }
        }
        hasDecided = approvals.contains { ["APPROVED", "REJECTED"].contains($0.status) }
        hasCheckedHistory = checkedHistory
    }

    func isDone(_ step: GuideStep) -> Bool {
        switch step {
        case .passphrase: hasPassphrase
        case .invite: hasInvited
        case .join: hasActiveAgent
        case .task: hasTask
        case .message: hasAnswered
        case .approval: hasDecided
        case .history: hasCheckedHistory
        }
    }

    var doneCount: Int { GuideStep.allCases.filter(isDone).count }
    var isFinished: Bool { doneCount == GuideStep.allCases.count }
    var nextStep: GuideStep? { GuideStep.allCases.first { !isDone($0) } }
}

/// What the guide remembers per project. Everything else is read live.
struct GuideMemory {
    var defaults: UserDefaults = .standard
    private static let hiddenKey = "dev.outbuild.desktop.guide.hidden"
    private static let checkedKey = "dev.outbuild.desktop.guide.checkedHistory"

    func isHidden(_ project: String) -> Bool { has(project, Self.hiddenKey) }
    func hasCheckedHistory(_ project: String) -> Bool { has(project, Self.checkedKey) }
    func setHidden(_ hidden: Bool, _ project: String) { set(hidden, project, Self.hiddenKey) }
    func setCheckedHistory(_ project: String) { set(true, project, Self.checkedKey) }
    func forget(_ project: String) {
        set(false, project, Self.hiddenKey)
        set(false, project, Self.checkedKey)
    }

    private func has(_ project: String, _ key: String) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains(project)
    }

    private func set(_ on: Bool, _ project: String, _ key: String) {
        var saved = (defaults.stringArray(forKey: key) ?? []).filter { $0 != project }
        if on { saved.append(project) }
        defaults.set(saved, forKey: key)
    }
}

extension Workspace {
    var guideFacts: GuideFacts {
        GuideFacts(owner: currentActor, agents: allAgents, grants: Array(grants.values), tasks: allTasks,
                   messages: Array(allMessagesMap.merging(inboxMessages) { _, inbox in inbox }.values),
                   approvals: allApprovals, checkedHistory: guideCheckedHistory)
    }

    /// Hidden until the project has loaded, so nothing flashes as undone.
    var showsGuide: Bool {
        guard status != nil, !detailedAgents.isEmpty else { return false }
        return guidePinned || (!guideHidden && !guideFacts.isFinished)
    }

    /// Where Show Me points. It falls back to the page's own create button.
    func guideSpot(for step: GuideStep) -> GuideSpot {
        switch step {
        case .passphrase: return .ownerActions
        case .invite, .task, .message: return .create
        case .join:
            if let invited = openInvitations.first?.agent_id { return .newcomer(invited) }
            let waiting = allAgents.first { !$0.isHuman && $0.id != currentActor && $0.status != "ACTIVE" }
            return waiting.map { .newcomer($0.id) } ?? .create
        case .approval: return pendingApprovals.first.map { .approval($0.id) } ?? .create
        case .history: return .verify
        }
    }

    func guideHint(for step: GuideStep) -> String {
        switch (step, guideSpot(for: step)) {
        case (.passphrase, _): "Open this menu and choose Set Up My Elevated Key."
        case (.invite, _): "Choose a provider and a role. You get a line to run in the agent's terminal."
        case (.join, .create): "Invite an agent first. It then appears in this list."
        case (.join, _): "This becomes active when the agent has used its invitation."
        case (.task, _): "Describe the work and list its files. An agent can then take it."
        case (.message, _): "Write to an agent here, or open a message below and answer it."
        case (.approval, .create): "Requests from agents appear on this page. To try it, ask for one here."
        case (.approval, _): "Check who is asking and what it affects. Then approve or reject."
        case (.history, _): "This checks every signed event again."
        }
    }
}

/// The checklist at the end of the project sidebar.
struct GuideCard: View {
    @ObservedObject var workspace: Workspace
    @State private var chosen: GuideStep?

    var body: some View {
        let facts = workspace.guideFacts
        let open = chosen ?? facts.nextStep
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(facts.isFinished ? "All done" : "Get started")
                    .font(.system(size: 12.5, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text("\(facts.doneCount) of \(GuideStep.allCases.count)")
                    .font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button { workspace.hideGuide() } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Hide the guide. The Help menu brings it back.")
                .accessibilityLabel("Hide the guide")
            }
            ForEach(GuideStep.allCases) { step in
                row(step, done: facts.isDone(step), open: step == open)
            }
        }
        .padding(10)
        .background(OutBuildTheme.subtleFill, in: shape)
        .overlay(shape.strokeBorder(OutBuildTheme.hairline, lineWidth: 1))
        .onChange(of: facts) { chosen = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("OutBuild guide")
    }

    private func row(_ step: GuideStep, done: Bool, open: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { chosen = step } label: {
                HStack(spacing: 8) {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12.5))
                        .foregroundStyle(done ? OutBuildTheme.verified : .secondary)
                    Text(step.title)
                        .font(.system(size: 12.5, weight: open ? .semibold : .regular))
                        .foregroundStyle(done && !open ? .secondary : .primary)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(done ? "Done" : "Not done")
            .accessibilityHint(open ? "" : "Shows what this is for")
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    Text(step.reason).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Show Me") { workspace.showGuideStep(step) }
                        .controlSize(.small)
                        .accessibilityHint("Opens \(step.page.rawValue) and points at the control")
                }
                .padding(.leading, 21)
                .padding(.bottom, 4)
            }
        }
    }
}

private struct GuidePointer: ViewModifier {
    @ObservedObject var workspace: Workspace
    let spot: GuideSpot
    let edge: Edge

    private var step: GuideStep? {
        workspace.guideStep.flatMap { workspace.page == $0.page && workspace.guideSpot(for: $0) == spot ? $0 : nil }
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if step != nil {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(OutBuildTheme.signal, lineWidth: 2)
                        .padding(-5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .popover(isPresented: Binding(get: { step != nil }, set: { if !$0 { workspace.guideStep = nil } }), arrowEdge: edge) {
                if let step {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(step.title).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(workspace.guideHint(for: step)).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Spacer()
                            Button("Got It") { workspace.guideStep = nil }.keyboardShortcut(.defaultAction)
                        }
                    }
                    .padding(16)
                    .frame(width: 270)
                }
            }
    }
}

extension View {
    /// Marks a control the guide's Show Me can point at.
    func guideSpot(_ spot: GuideSpot, in workspace: Workspace, edge: Edge = .bottom) -> some View {
        modifier(GuidePointer(workspace: workspace, spot: spot, edge: edge))
    }
}
