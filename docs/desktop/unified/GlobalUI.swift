import AppKit
import SwiftUI

enum PaletteScope: String, CaseIterable, Hashable, Identifiable {
  case currentProject = "This Project"
  case allProjects = "All Projects"
  case cli = "CLI Commands"
  var id: String { rawValue }
}

enum SigningMode: String, CaseIterable, Identifiable {
  case owner = "You"
  case readOnly = "Read-Only"
  var id: String { rawValue }
  var subtitle: String {
    switch self {
    case .owner: "Signing active · Owner"
    case .readOnly: "Browse without writes"
    }
  }
  var canMutate: Bool { self == .owner }
}

struct ProtoProject: Identifiable, Hashable {
  let id: Int
  var name: String
  var monogram: String
  var path: String
  var modeLabel: String
  var eventCount: Int
  var isEmptyProject: Bool = false
  var isRemoved: Bool = false
  var isMissing: Bool = false
  var suggestedPath: String?

  static let initial: [ProtoProject] = [
    ProtoProject(
      id: 0,
      name: "OutBuild",
      monogram: "OB",
      path: "~/Projects/OutBuild",
      modeLabel: "Personal · v1.1.1-rc.1",
      eventCount: 518
    ),
    ProtoProject(
      id: 1,
      name: "Little Systems",
      monogram: "LS",
      path: "~/Projects/Little Systems",
      modeLabel: "Team · Online",
      eventCount: 1423
    ),
    ProtoProject(
      id: 2,
      name: "Archive Studio",
      monogram: "AS",
      path: "~/Projects/Archive-Moved",
      modeLabel: "Personal",
      eventCount: 204,
      isMissing: true,
      suggestedPath: "~/Work/Archive Studio"
    ),
  ]

  static func makeMonogram(from name: String) -> String {
    let words = name.split { !$0.isLetter && !$0.isNumber }
    if words.count >= 2 {
      return String(words[0].prefix(1) + words[1].prefix(1)).uppercased()
    }
    let clean = words.first.map(String.init) ?? name
    return String(clean.prefix(2)).uppercased()
  }
}

struct SampleApproval: Identifiable, Hashable {
  let id: String
  let title: String
  let projectID: Int
  let projectName: String
  let tier: String
  let requester: String
  let action: String
  let reason: String
  var status: String = "PENDING"

  static let samples: [SampleApproval] = [
    SampleApproval(
      id: "mac-project-rail-antigravity-takeover",
      title: "Transfer mac-project-rail task lease",
      projectID: 0,
      projectName: "OutBuild",
      tier: "ORCHESTRATOR",
      requester: "antigravity",
      action: "task.takeover:mac-project-rail",
      reason: "Continue native macOS workspace prototype iteration after Codex usage limit."
    ),
    SampleApproval(
      id: "grant-macos-desktop-scope",
      title: "Grant apps/desktop/macos path scope",
      projectID: 0,
      projectName: "OutBuild",
      tier: "HUMAN",
      requester: "antigravity",
      action: "agent.activate:grant_scope(apps/desktop/macos)",
      reason: "Needed before porting the approved unified prototype back into OutBuild for Mac."
    ),
  ]
}

struct SampleCLICommand: Identifiable, Hashable {
  let id: String
  let path: String
  let category: String
  let summary: String
  let example: String
  let requiresElevated: Bool

  static let catalog: [SampleCLICommand] = [
    SampleCLICommand(id: "status", path: "outbuild status", category: "Workspace", summary: "Inspect active project state, mode, integrity, and leases", example: "outbuild status --json", requiresElevated: false),
    SampleCLICommand(id: "verify", path: "outbuild verify", category: "Workspace", summary: "Verify cryptographic event chain and local SQLite cache", example: "outbuild verify", requiresElevated: false),
    SampleCLICommand(id: "doctor", path: "outbuild doctor", category: "Workspace", summary: "Diagnose daemon health, keychains, and project configuration", example: "outbuild doctor", requiresElevated: false),
    SampleCLICommand(id: "tui", path: "outbuild tui", category: "Workspace", summary: "Open the terminal control room for the current project", example: "outbuild tui", requiresElevated: false),
    SampleCLICommand(id: "attention", path: "outbuild attention", category: "Inbox & Approvals", summary: "List pending actions, offers, handoffs, and reviews for you", example: "outbuild attention --details", requiresElevated: false),
    SampleCLICommand(id: "msg-inbox", path: "outbuild message inbox", category: "Inbox & Approvals", summary: "Read workspace messages addressed to the active actor", example: "outbuild message inbox --cursor", requiresElevated: false),
    SampleCLICommand(id: "msg-post", path: "outbuild message post", category: "Inbox & Approvals", summary: "Send a signed FYI, ACTION, BLOCKER, or DECISION message", example: "outbuild message post --to codex --kind FYI --subject \"Review\" --body \"...\"", requiresElevated: false),
    SampleCLICommand(id: "msg-ack", path: "outbuild message ack", category: "Inbox & Approvals", summary: "Acknowledge a message or resolve an incoming BLOCKER", example: "outbuild message ack --id msg-...", requiresElevated: false),
    SampleCLICommand(id: "appr-list", path: "outbuild approval list", category: "Inbox & Approvals", summary: "List pending and historical governed approvals", example: "outbuild approval list --details", requiresElevated: false),
    SampleCLICommand(id: "appr-approve", path: "outbuild approval approve", category: "Inbox & Approvals", summary: "Approve a pending orchestrator or elevated human request", example: "outbuild approval approve --id mac-project-rail-antigravity-takeover", requiresElevated: true),
    SampleCLICommand(id: "task-list", path: "outbuild task list", category: "Tasks", summary: "List active and historical tasks with scope leases", example: "outbuild task list", requiresElevated: false),
    SampleCLICommand(id: "task-take", path: "outbuild task take", category: "Tasks", summary: "Claim an available task and acquire its protected path lease", example: "outbuild task take --id <task-id>", requiresElevated: false),
    SampleCLICommand(id: "task-handoff", path: "outbuild task handoff", category: "Tasks", summary: "Hand off an active task cleanly with context summary", example: "outbuild task handoff --id <task-id> --to antigravity --summary \"...\"", requiresElevated: false),
    SampleCLICommand(id: "task-takeover", path: "outbuild task takeover", category: "Tasks", summary: "Take over a task using an approved takeover record", example: "outbuild task takeover --id mac-project-rail --summary \"...\"", requiresElevated: false),
    SampleCLICommand(id: "doc-list", path: "outbuild document list", category: "Documents", summary: "List governed project documents and their active versions", example: "outbuild document list", requiresElevated: false),
    SampleCLICommand(id: "doc-update", path: "outbuild document update", category: "Documents", summary: "Update a governed document with optimistic base-version check", example: "outbuild document update --id project-context --base-version 34 --section \"Current first priority\"", requiresElevated: false),
    SampleCLICommand(id: "agent-list", path: "outbuild agent list", category: "Agents & Profiles", summary: "Inspect registered human and agent principals and path scopes", example: "outbuild agent list --details", requiresElevated: false),
    SampleCLICommand(id: "agent-grant", path: "outbuild agent grant", category: "Agents & Profiles", summary: "Issue an onboarding registration grant for a new agent", example: "outbuild agent grant --id claude --scopes docs,internal", requiresElevated: true),
    SampleCLICommand(id: "prof-list", path: "outbuild profile list", category: "Agents & Profiles", summary: "List all remembered OutBuild projects and signing profiles on this Mac", example: "outbuild profile list --json", requiresElevated: false),
    SampleCLICommand(id: "prof-relocate", path: "outbuild profile relocate", category: "Agents & Profiles", summary: "Update saved OutBuild paths after a project folder moved or renamed", example: "outbuild profile relocate --project-id <id> --path <dir>", requiresElevated: false),
    SampleCLICommand(id: "prof-remove", path: "outbuild profile remove-project", category: "Agents & Profiles", summary: "Unregister a project from this Mac and purge cached credentials", example: "outbuild profile remove-project --project-id <id> --purge-credentials=true", requiresElevated: false),
  ]
}

struct PaletteEntry: Identifiable, Hashable {
  enum Destination: Hashable {
    case global(GlobalPage)
    case project(Int)
    case request(project: Int, id: Int, page: Page)
    case cli(SampleCLICommand)
    case newProject
    case openFolder
  }
  let id: String
  let category: String
  let title: String
  let subtitle: String
  let symbol: String
  let destination: Destination
}

struct ProjectMonogramTile: View {
  let monogram: String
  let selected: Bool
  let hovered: Bool
  let size: CGFloat

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: selected || hovered ? size * 0.32 : size * 0.5, style: .continuous)
    Text(monogram)
      .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
      .foregroundStyle(selected ? OutBuildTheme.signal : .primary)
      .frame(width: size, height: size)
      .background(
        selected || hovered
          ? OutBuildTheme.signal.opacity(selected ? 0.16 : 0.09)
          : Color(nsColor: .controlBackgroundColor),
        in: shape
      )
      .clipShape(shape)
      .overlay(
        shape.strokeBorder(
          selected ? OutBuildTheme.signal.opacity(0.45) : OutBuildTheme.hairline,
          lineWidth: 1
        )
      )
  }
}

struct IdentityFooterButton: View {
  @Binding var signingMode: SigningMode
  let accent: Color
  @State private var openPopover = false

  var body: some View {
    VStack(spacing: 0) {
      Divider().overlay(OutBuildTheme.hairline)
      Button {
        openPopover.toggle()
      } label: {
        HStack(spacing: 9) {
          Image(systemName: signingMode == .owner ? "person.crop.circle.badge.checkmark" : "eye.circle")
            .font(.system(size: 17))
            .foregroundStyle(signingMode.canMutate ? OutBuildTheme.verified : .secondary)
          VStack(alignment: .leading, spacing: 1) {
            Text(signingMode.rawValue)
              .font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(.primary)
            Text(signingMode.subtitle)
              .font(.system(size: 10.5))
              .foregroundStyle(signingMode.canMutate ? OutBuildTheme.verified : .secondary)
          }
          Spacer()
          Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("Switch active signing identity or read-only mode")
      .popover(isPresented: $openPopover, arrowEdge: .top) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Signing Identity")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 6)
          ForEach(SigningMode.allCases) { mode in
            let active = mode == signingMode
            Button {
              signingMode = mode
              openPopover = false
            } label: {
              HStack(spacing: 9) {
                Image(systemName: active ? "checkmark" : (mode == .owner ? "key" : "eye"))
                  .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                  .foregroundStyle(active ? accent : .secondary)
                  .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                  Text(mode.rawValue)
                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(.primary)
                  Text(mode.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                }
                Spacer()
              }
              .padding(.horizontal, 8)
              .padding(.vertical, 6)
              .background(active ? OutBuildTheme.selectionFill : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
        .padding(8)
        .frame(width: 232)
      }
    }
  }
}

struct GlobalSidebarView: View {
  let activePage: GlobalPage
  let pendingAttentionCount: Int
  let missingCount: Int
  let totalProjectsCount: Int
  @Binding var signingMode: SigningMode
  let onSelectPage: (GlobalPage) -> Void
  let onOpenFolder: () -> Void
  let onNewProject: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 2) {
        Text("OutBuild")
          .font(.system(size: 17, weight: .semibold))
          .accessibilityAddTraits(.isHeader)
        Text("All Projects & Identity")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .frame(minHeight: 64)

      Divider().padding(.horizontal, 16)

      ScrollView {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(GlobalPage.allCases, id: \.self) { page in
            let selected = page == activePage
            let count = badgeCount(for: page)
            Button {
              onSelectPage(page)
            } label: {
              HStack(spacing: 9) {
                Image(systemName: page.symbol)
                  .font(.system(size: 13.5, weight: .medium))
                  .foregroundStyle(selected ? OutBuildTheme.signal : .secondary)
                  .frame(width: 18)
                Text(page.rawValue)
                  .font(.system(size: 13, weight: selected ? .semibold : .regular))
                  .foregroundStyle(.primary)
                Spacer()
                if count > 0 {
                  Text("\(count)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(page == .projects && missingCount > 0 ? OutBuildTheme.halted : OutBuildTheme.signal)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                      (page == .projects && missingCount > 0 ? OutBuildTheme.halted : OutBuildTheme.signal).opacity(0.14),
                      in: Capsule()
                    )
                }
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 8)
              .background(
                selected ? OutBuildTheme.signal.opacity(0.14) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
              )
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }

          Divider().padding(.vertical, 10)

          Text("Workspace Actions")
            .font(.callout.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.bottom, 2)

          Button(action: onOpenFolder) {
            Label("Open Folder…", systemImage: "folder")
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, 10)
              .padding(.vertical, 6)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          Button(action: onNewProject) {
            Label("New Project…", systemImage: "folder.badge.plus")
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, 10)
              .padding(.vertical, 6)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
        .padding(12)
      }
    }
    .safeAreaInset(edge: .bottom) {
      IdentityFooterButton(signingMode: $signingMode, accent: OutBuildTheme.signal)
    }
  }

  private func badgeCount(for page: GlobalPage) -> Int {
    switch page {
    case .attention: pendingAttentionCount
    case .projects: missingCount > 0 ? missingCount : totalProjectsCount
    case .identities: 0
    }
  }
}

struct GlobalAttentionView: View {
  enum Filter: String, CaseIterable, Identifiable {
    case all = "All"
    case reviews = "Reviews"
    case approvals = "Approvals"
    var id: String { rawValue }
  }

  let projects: [ProtoProject]
  let requests: [Request]
  @Binding var approvals: [SampleApproval]
  let canMutate: Bool
  let providerMark: (String, CGFloat) -> AnyView
  let onOpenRequest: (Int, Int, Page) -> Void
  let onOpenProjects: () -> Void
  let onRelocateSuggested: (ProtoProject) -> Void

  @State private var filter: Filter = .all
  @State private var pendingAction: (SampleApproval, Bool)?

  private var missingProjects: [ProtoProject] {
    projects.filter { $0.isMissing && !$0.isRemoved }
  }
  private var activeProjects: [ProtoProject] {
    projects.filter { !$0.isMissing && !$0.isRemoved && !$0.isEmptyProject }
  }
  private var pendingApprovals: [SampleApproval] {
    approvals.filter { $0.status == "PENDING" }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Needs You")
            .font(.system(size: 26, weight: .bold))
          Text("Cross-project reviews, pending approvals, and folder health.")
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        Spacer()
        QuietFilterTabs(
          options: Filter.allCases,
          selection: $filter,
          label: \.rawValue,
          count: { opt in
            switch opt {
            case .all: pendingApprovals.count + activeProjects.reduce(0) { $0 + requestsFor($1.id).count }
            case .reviews: activeProjects.reduce(0) { $0 + requestsFor($1.id).count }
            case .approvals: pendingApprovals.count
            }
          }
        )
      }
      .padding(.horizontal, 28)
      .padding(.vertical, 18)

      Divider().overlay(OutBuildTheme.hairline)

      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          if !missingProjects.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
              ForEach(missingProjects) { project in
                HStack(spacing: 12) {
                  Image(systemName: "folder.badge.questionmark")
                    .font(.title3)
                    .foregroundStyle(OutBuildTheme.halted)
                  VStack(alignment: .leading, spacing: 2) {
                    Text("\(project.name) folder not found at \(project.path)")
                      .font(.system(size: 13, weight: .semibold))
                    if let candidate = project.suggestedPath {
                      Text("Detected relocated project at \(candidate)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    }
                  }
                  Spacer()
                  if project.suggestedPath != nil {
                    Button("Relocate") { onRelocateSuggested(project) }
                      .buttonStyle(.borderedProminent)
                      .tint(OutBuildTheme.signal)
                      .controlSize(.small)
                  }
                  Button("Manage Projects") { onOpenProjects() }
                    .controlSize(.small)
                }
                .padding(14)
                .background(OutBuildTheme.halted.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                  RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(OutBuildTheme.halted.opacity(0.25))
                )
              }
            }
          }

          if filter != .reviews && !approvals.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
              GroupHeaderRow(
                title: "Governed Approvals",
                count: pendingApprovals.count,
                symbol: "checkmark.shield",
                tint: OutBuildTheme.signal
              )
              .padding(.horizontal, -12)

              VStack(spacing: 0) {
                ForEach(approvals) { approval in
                  HStack(alignment: .top, spacing: 12) {
                    StatusGlyph(status: approval.status, size: 15)
                      .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                      HStack(spacing: 8) {
                        Text(approval.title)
                          .font(.system(size: 13.5, weight: .semibold))
                        Text(approval.tier)
                          .font(.system(size: 10.5, weight: .semibold))
                          .foregroundStyle(approval.tier == "HUMAN" ? OutBuildTheme.caution : OutBuildTheme.signal)
                          .padding(.horizontal, 6)
                          .padding(.vertical, 2)
                          .background(
                            (approval.tier == "HUMAN" ? OutBuildTheme.caution : OutBuildTheme.signal).opacity(0.14),
                            in: Capsule()
                          )
                      }
                      Text("\(approval.projectName) · requested by \(approval.requester) · \(approval.action)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                      Text(approval.reason)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if approval.status == "PENDING" {
                      HStack(spacing: 8) {
                        Button("Reject") { pendingAction = (approval, false) }
                          .controlSize(.small)
                          .disabled(!canMutate)
                        Button("Approve") { pendingAction = (approval, true) }
                          .buttonStyle(.borderedProminent)
                          .tint(OutBuildTheme.signal)
                          .controlSize(.small)
                          .disabled(!canMutate)
                      }
                    } else {
                      Text(approval.status.capitalized)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(OutBuildTheme.statusColor(approval.status))
                    }
                  }
                  .padding(14)
                  if approval.id != approvals.last?.id {
                    Divider().overlay(OutBuildTheme.hairline)
                  }
                }
              }
              .background(OutBuildTheme.editorialCanvas, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                  .strokeBorder(OutBuildTheme.hairline)
              )
            }
          }

          if filter != .approvals {
            ForEach(activeProjects) { project in
              let items = requestsFor(project.id)
              if !items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                  GroupHeaderRow(
                    title: project.name,
                    count: items.count,
                    symbol: "bubble.left.and.bubble.right",
                    tint: OutBuildTheme.signal
                  )
                  .padding(.horizontal, -12)

                  VStack(spacing: 0) {
                    ForEach(items) { req in
                      Button {
                        onOpenRequest(project.id, req.id, .discussion)
                      } label: {
                        HStack(alignment: .top, spacing: 12) {
                          providerMark(req.author, 20)
                            .padding(.top, 2)
                          VStack(alignment: .leading, spacing: 3) {
                            Text(req.title)
                              .font(.system(size: 14, weight: .semibold))
                              .foregroundStyle(.primary)
                            Text("\(req.author) asked: \(req.question)")
                              .font(.system(size: 12.5))
                              .foregroundStyle(.secondary)
                              .lineLimit(2)
                          }
                          Spacer()
                          Text("Open Review")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(OutBuildTheme.signal)
                          Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        }
                        .padding(14)
                        .contentShape(Rectangle())
                      }
                      .buttonStyle(.plain)
                      if req.id != items.last?.id {
                        Divider().overlay(OutBuildTheme.hairline)
                      }
                    }
                  }
                  .background(OutBuildTheme.editorialCanvas, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                  .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                      .strokeBorder(OutBuildTheme.hairline)
                  )
                }
              }
            }
          }
        }
        .padding(28)
      }
      .outbuildScrollEdge(.top)
    }
    .background(OutBuildTheme.windowCanvas)
    .alert(
      pendingAction?.1 == true ? "Approve governed request?" : "Reject governed request?",
      isPresented: Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } }),
      presenting: pendingAction
    ) { pair in
      Button("Cancel", role: .cancel) {}
      Button(pair.1 ? "Approve" : "Reject", role: pair.1 ? nil : .destructive) {
        if let idx = approvals.firstIndex(where: { $0.id == pair.0.id }) {
          approvals[idx].status = pair.1 ? "APPROVED" : "REJECTED"
        }
      }
    } message: { pair in
      Text("\(pair.0.title)\nAction: \(pair.0.action)\nTier: \(pair.0.tier)\n\nSimulated decision in prototype.")
    }
  }

  private func requestsFor(_ projectID: Int) -> [Request] {
    requests.filter { $0.id / 2 == projectID }
  }
}

struct GlobalProjectsHubView: View {
  enum Filter: String, CaseIterable, Identifiable {
    case all = "All"
    case active = "Active"
    case missing = "Missing"
    var id: String { rawValue }
  }

  let projects: [ProtoProject]
  let currentProjectID: Int
  let isInGlobalMode: Bool
  let canMutate: Bool
  let onOpenProject: (Int) -> Void
  let onOpenFolder: () -> Void
  let onNewProject: () -> Void
  let onRelocateSuggested: (ProtoProject) -> Void
  let onLocateProject: (ProtoProject) -> Void
  let onSimulateMove: (ProtoProject) -> Void
  let onRemoveProject: (ProtoProject) -> Void

  @State private var filter: Filter = .all
  @State private var query = ""
  @State private var pendingRemoval: ProtoProject?

  private var visibleProjects: [ProtoProject] {
    projects.filter { !$0.isRemoved }.filter { item in
      switch filter {
      case .all: true
      case .active: !item.isMissing
      case .missing: item.isMissing
      }
    }.filter { item in
      let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
      return q.isEmpty || item.name.localizedCaseInsensitiveContains(q) || item.path.localizedCaseInsensitiveContains(q)
    }
  }

  var body: some View {
    let activeList = visibleProjects.filter { !$0.isMissing }
    let missingList = visibleProjects.filter { $0.isMissing }

    VStack(spacing: 0) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Projects")
            .font(.system(size: 26, weight: .bold))
          Text("Open a workspace, initialize a new project, or repair a moved folder.")
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        Spacer()
      }
      .padding(.horizontal, 28)
      .padding(.top, 18)
      .padding(.bottom, 12)

      HStack(spacing: 10) {
        QuietFilterTabs(
          options: Filter.allCases,
          selection: $filter,
          label: \.rawValue,
          count: { opt in
            let all = projects.filter { !$0.isRemoved }
            switch opt {
            case .all: return all.count
            case .active: return all.filter { !$0.isMissing }.count
            case .missing: return all.filter { $0.isMissing }.count
            }
          }
        )
        Spacer()
        TextField("Filter projects…", text: $query)
          .textFieldStyle(.roundedBorder)
          .frame(width: 190)
        Button("Open Folder…", systemImage: "folder") { onOpenFolder() }
          .controlSize(.small)
        Button("New Project", systemImage: "folder.badge.plus") { onNewProject() }
          .buttonStyle(.borderedProminent)
          .tint(OutBuildTheme.signal)
          .controlSize(.small)
          .disabled(!canMutate)
      }
      .padding(.horizontal, 28)
      .padding(.bottom, 12)

      Divider().overlay(OutBuildTheme.hairline)

      if visibleProjects.isEmpty {
        ContentUnavailableView(
          "No Matching Projects",
          systemImage: "square.grid.2x2",
          description: Text("Open an OutBuild folder (⌘O) or create a new project (⌘⇧N).")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            if !missingList.isEmpty {
              VStack(alignment: .leading, spacing: 8) {
                GroupHeaderRow(title: "Missing or Moved Folders", count: missingList.count, symbol: "folder.badge.questionmark", tint: OutBuildTheme.halted)
                  .padding(.horizontal, -12)
                ForEach(missingList) { project in
                  projectCard(project)
                }
              }
            }
            if !activeList.isEmpty {
              VStack(alignment: .leading, spacing: 8) {
                GroupHeaderRow(title: "OutBuild Projects", count: activeList.count, symbol: "checkmark.seal", tint: OutBuildTheme.verified)
                  .padding(.horizontal, -12)
                ForEach(activeList) { project in
                  projectCard(project)
                }
              }
            }
          }
          .padding(28)
        }
        .outbuildScrollEdge(.top)
      }
    }
    .background(OutBuildTheme.windowCanvas)
    .alert(
      "Remove \"\(pendingRemoval?.name ?? "Project")\" from OutBuild?",
      isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
      presenting: pendingRemoval
    ) { target in
      Button("Cancel", role: .cancel) {}
      Button("Remove from OutBuild", role: .destructive) {
        onRemoveProject(target)
      }
    } message: { target in
      Text("Removes saved profiles, cached events, and Keychain credentials on this Mac for \(target.path). Project files on disk are not deleted.")
    }
  }

  private func projectCard(_ project: ProtoProject) -> some View {
    let selected = !isInGlobalMode && project.id == currentProjectID && !project.isMissing
    return HStack(spacing: 14) {
      ProjectMonogramTile(monogram: project.monogram, selected: selected, hovered: false, size: 40)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          Text(project.name)
            .font(.system(size: 14, weight: .semibold))
          if project.isMissing {
            Label("Missing", systemImage: "folder.badge.questionmark")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(OutBuildTheme.halted)
              .padding(.horizontal, 7)
              .padding(.vertical, 2)
              .background(OutBuildTheme.halted.opacity(0.12), in: Capsule())
          } else {
            Text(project.modeLabel)
              .font(.system(size: 11.5))
              .foregroundStyle(.secondary)
          }
        }
        Text(project.path)
          .font(.system(size: 11.5, design: .monospaced))
          .foregroundStyle(.secondary)
        if project.isMissing, let candidate = project.suggestedPath {
          Text("Detected folder with matching project ID: \(candidate)")
            .font(.system(size: 11.5))
            .foregroundStyle(OutBuildTheme.signal)
        } else {
          Text("\(project.eventCount) verified events")
            .font(.system(size: 11.5))
            .foregroundStyle(.tertiary)
        }
      }
      Spacer()
      if project.isMissing {
        if project.suggestedPath != nil {
          Button("Relocate") { onRelocateSuggested(project) }
            .buttonStyle(.borderedProminent)
            .tint(OutBuildTheme.signal)
            .controlSize(.small)
        }
        Button("Locate…") { onLocateProject(project) }
          .controlSize(.small)
        Button("Remove") { pendingRemoval = project }
          .controlSize(.small)
      } else {
        Menu {
          Button("Open Project") { onOpenProject(project.id) }
          Button("Simulate Folder Moved") { onSimulateMove(project) }
          Divider()
          Button("Remove from OutBuild…", role: .destructive) { pendingRemoval = project }
        } label: {
          Image(systemName: "ellipsis.circle")
            .font(.system(size: 15))
            .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()

        Button("Open") { onOpenProject(project.id) }
          .buttonStyle(.borderedProminent)
          .tint(OutBuildTheme.signal)
          .controlSize(.small)
      }
    }
    .padding(14)
    .background(OutBuildTheme.editorialCanvas, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(selected ? OutBuildTheme.signal.opacity(0.45) : OutBuildTheme.hairline)
    )
  }
}

struct GlobalIdentitiesCLIView: View {
  @Binding var signingMode: SigningMode
  let onOpenCLICatalog: () -> Void
  let providerMark: (String, CGFloat) -> AnyView

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Identities & CLI")
            .font(.system(size: 26, weight: .bold))
          Text("Global signing key posture and installed OutBuild core CLI telemetry.")
            .font(.callout)
            .foregroundStyle(.secondary)
        }

        VStack(alignment: .leading, spacing: 12) {
          Text("Active Signing Mode")
            .font(.headline)
          Picker("Signing Mode", selection: $signingMode) {
            ForEach(SigningMode.allCases) { mode in
              Text("\(mode.rawValue) — \(mode.subtitle)").tag(mode)
            }
          }
          .pickerStyle(.radioGroup)
          if !signingMode.canMutate {
            Label("Read-Only View disables reply composers, approvals, and project initialization.", systemImage: "eye")
              .font(.callout)
              .foregroundStyle(.secondary)
          }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OutBuildTheme.editorialCanvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(OutBuildTheme.hairline))

        VStack(alignment: .leading, spacing: 12) {
          Text("Registered Principals")
            .font(.headline)
          ForEach(["You", "Claude", "Codex", "OpenCode"], id: \.self) { name in
            HStack(spacing: 12) {
              if name == "You" {
                Image(systemName: "person.crop.circle.badge.checkmark")
                  .font(.system(size: 20))
                  .foregroundStyle(OutBuildTheme.verified)
              } else {
                providerMark(name, 20)
              }
              VStack(alignment: .leading, spacing: 2) {
                Text(name)
                  .font(.system(size: 13.5, weight: .semibold))
                Text(name == "You" ? "OWNER · Scope * · Primary + Elevated Key" : "AGENT · Scoped implementer / contributor")
                  .font(.system(size: 11.5))
                  .foregroundStyle(.secondary)
              }
              Spacer()
              StatusGlyph(status: "ACTIVE", size: 12)
              Text("Active")
                .font(.system(size: 11.5))
                .foregroundStyle(OutBuildTheme.verified)
            }
            if name != "OpenCode" {
              Divider().overlay(OutBuildTheme.hairline)
            }
          }
        }
        .padding(18)
        .background(OutBuildTheme.editorialCanvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(OutBuildTheme.hairline))

        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text("OutBuild Core CLI")
              .font(.headline)
            Spacer()
            Button("Browse CLI Catalog (⌘⇧K)") { onOpenCLICatalog() }
              .buttonStyle(.borderedProminent)
              .tint(OutBuildTheme.signal)
              .controlSize(.small)
          }
          InspectorRow(label: "Executable", value: "~/.local/bin/outbuild", monospaced: true)
          InspectorRow(label: "Build", value: "1.1.1-rc.1.dev · dfc631c", monospaced: true)
          InspectorRow(label: "Coverage", value: "99 CLI paths · 46 MCP tools · Schema 3")
        }
        .padding(18)
        .background(OutBuildTheme.editorialCanvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(OutBuildTheme.hairline))
      }
      .padding(28)
      .frame(maxWidth: 820, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(OutBuildTheme.windowCanvas)
  }
}

struct EmptyProjectWelcomeView: View {
  let project: ProtoProject
  let canMutate: Bool
  let onActionNotice: (String) -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        HStack(spacing: 14) {
          ProjectMonogramTile(monogram: project.monogram, selected: true, hovered: false, size: 48)
          VStack(alignment: .leading, spacing: 4) {
            Text(project.name)
              .font(.system(size: 28, weight: .bold))
            Text("\(project.path) · \(project.modeLabel)")
              .font(.system(size: 12.5, design: .monospaced))
              .foregroundStyle(.secondary)
          }
        }

        Divider().overlay(OutBuildTheme.hairline)

        Text("Get started")
          .font(.title3.weight(.semibold))

        HStack(spacing: 14) {
          starterCard(
            title: "Add an agent",
            detail: "Grant Claude, Codex, or OpenCode scoped access to collaborate here.",
            symbol: "person.badge.plus"
          ) { onActionNotice("Simulated onboarding: outbuild agent grant --id claude") }

          starterCard(
            title: "Write project context",
            detail: "Record architecture notes and conventions in project-context.",
            symbol: "doc.text"
          ) { onActionNotice("Simulated onboarding: outbuild document create --id project-context") }

          starterCard(
            title: "Create a task",
            detail: "Declare protected paths and hand work off with a cryptographic lease.",
            symbol: "checklist"
          ) { onActionNotice("Simulated onboarding: outbuild task create --id initial-setup") }
        }
      }
      .padding(34)
      .frame(maxWidth: 860, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(OutBuildTheme.editorialCanvas)
  }

  private func starterCard(title: String, detail: String, symbol: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 10) {
        Image(systemName: symbol)
          .font(.title2)
          .foregroundStyle(OutBuildTheme.signal)
        Text(title)
          .font(.system(size: 14.5, weight: .semibold))
          .foregroundStyle(.primary)
        Text(detail)
          .font(.system(size: 12.5))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        Spacer()
        Label("Try in prototype", systemImage: "arrow.right")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(canMutate ? OutBuildTheme.signal : .secondary)
      }
      .padding(16)
      .frame(maxWidth: .infinity, minHeight: 155, alignment: .topLeading)
      .background(OutBuildTheme.windowCanvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(OutBuildTheme.hairline))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!canMutate)
  }
}

struct NewProjectSheet: View {
  @Binding var isPresented: Bool
  let onCreate: (String, String, String) -> Void

  @State private var name = ""
  @State private var folder = "~/Projects/new-workspace"
  @State private var mode = "Personal"

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Initialize New OutBuild Project")
        .font(.title3.bold())
      Text("Creates a prototype project tile in the far-left rail with onboarding cards.")
        .font(.callout)
        .foregroundStyle(.secondary)

      Form {
        TextField("Project Name", text: $name)
        TextField("Folder Path", text: $folder)
        Picker("Authority Mode", selection: $mode) {
          Text("Personal (Local SQLite)").tag("Personal")
          Text("Team (Shared HTTP)").tag("Team · Online")
        }
      }
      .formStyle(.grouped)

      HStack {
        Button("Cancel") { isPresented = false }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Initialize Project") {
          let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !trimmed.isEmpty else { return }
          onCreate(trimmed, folder, mode)
          isPresented = false
        }
        .buttonStyle(.borderedProminent)
        .tint(OutBuildTheme.signal)
        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(22)
    .frame(width: 440, height: 310)
  }
}

struct LocateProjectSheet: View {
  let project: ProtoProject
  @Binding var isPresented: Bool
  let onConfirm: (String) -> Void
  @State private var newPath = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Locate \"\(project.name)\"")
        .font(.title3.bold())
      Text("Updates the saved OutBuild project root without touching project files.")
        .font(.callout)
        .foregroundStyle(.secondary)

      TextField("Folder Path", text: $newPath)
        .textFieldStyle(.roundedBorder)
        .font(.system(.body, design: .monospaced))

      HStack {
        Button("Cancel") { isPresented = false }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Update Path") {
          let clean = newPath.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !clean.isEmpty else { return }
          onConfirm(clean)
          isPresented = false
        }
        .buttonStyle(.borderedProminent)
        .tint(OutBuildTheme.signal)
        .disabled(newPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(22)
    .frame(width: 440, height: 210)
    .onAppear {
      newPath = project.suggestedPath ?? project.path.replacingOccurrences(of: "-Moved", with: "")
    }
  }
}

struct CLICommandPreviewSheet: View {
  let command: SampleCLICommand
  let activeProjectName: String
  let signingMode: SigningMode
  @Binding var isPresented: Bool
  let onSimulatedRun: (String) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 10) {
        Image(systemName: "terminal")
          .font(.title2)
          .foregroundStyle(OutBuildTheme.signal)
        VStack(alignment: .leading, spacing: 2) {
          Text(command.path)
            .font(.title3.weight(.semibold))
          Text(command.category)
            .font(.callout)
            .foregroundStyle(.secondary)
        }
      }

      Text(command.summary)
        .font(.body)

      VStack(alignment: .leading, spacing: 6) {
        InspectorRow(label: "Project", value: activeProjectName)
        InspectorRow(label: "Signer", value: signingMode.rawValue)
        InspectorRow(label: "Example", value: command.example, monospaced: true)
      }
      .padding(12)
      .background(OutBuildTheme.windowCanvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

      if command.requiresElevated {
        Label("Requires elevated owner key or confirmation in Team/Personal governance.", systemImage: "lock.shield")
          .font(.callout)
          .foregroundStyle(OutBuildTheme.caution)
      }

      HStack {
        Button("Close") { isPresented = false }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Copy Command") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(command.example, forType: .string)
          onSimulatedRun("Copied: \(command.example)")
          isPresented = false
        }
        Button("Simulate Run") {
          onSimulatedRun("Simulated CLI: \(command.example)")
          isPresented = false
        }
        .buttonStyle(.borderedProminent)
        .tint(OutBuildTheme.signal)
      }
    }
    .padding(24)
    .frame(width: 490)
  }
}

struct GlobalCommandPaletteOverlay: View {
  @Binding var isPresented: Bool
  @Binding var scope: PaletteScope
  @Binding var query: String
  let inProject: Bool
  let activeProjectName: String
  let entries: [PaletteEntry]
  let onSelect: (PaletteEntry) -> Void

  @State private var selectedIndex = 0
  @FocusState private var focused: Bool

  private var visibleScopes: [PaletteScope] {
    inProject ? PaletteScope.allCases : [.allProjects, .cli]
  }

  private var filtered: [PaletteEntry] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let scoped = entries.filter { entry in
      switch scope {
      case .currentProject:
        if case .cli = entry.destination { return false }
        return entry.category.hasPrefix(activeProjectName)
      case .allProjects:
        if case .cli = entry.destination { return q.isEmpty ? false : true }
        return true
      case .cli:
        if case .cli = entry.destination { return true }
        return false
      }
    }
    guard !q.isEmpty else { return scoped }
    return scoped.filter {
      $0.title.localizedCaseInsensitiveContains(q)
        || $0.subtitle.localizedCaseInsensitiveContains(q)
        || $0.category.localizedCaseInsensitiveContains(q)
    }
  }

  var body: some View {
    let results = filtered
    ZStack {
      Color.black.opacity(0.24)
        .ignoresSafeArea()
        .onTapGesture { isPresented = false }

      VStack(spacing: 0) {
        HStack(spacing: 12) {
          OutwardFrameMark(size: 18, showTile: false)
          TextField("Search OutBuild projects, reviews, and CLI commands…", text: $query)
            .textFieldStyle(.plain)
            .font(.system(size: 15))
            .focused($focused)
            .onSubmit {
              if results.indices.contains(selectedIndex) {
                onSelect(results[selectedIndex])
              }
            }
          if !query.isEmpty {
            Button { query = "" } label: {
              Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)

        Picker("Search Scope", selection: $scope) {
          ForEach(visibleScopes) { item in
            Text(item.rawValue).tag(item)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 16)
        .padding(.bottom, 10)

        Divider().overlay(OutBuildTheme.hairline)

        if results.isEmpty {
          VStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
              .font(.title2)
              .foregroundStyle(.tertiary)
            Text("No matching results")
              .font(.headline)
            Text("Switch scope above to search All Projects or CLI Commands.")
              .font(.callout)
              .foregroundStyle(.secondary)
          }
          .frame(height: 260)
          .frame(maxWidth: .infinity)
        } else {
          ScrollViewReader { proxy in
            ScrollView {
              LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(Array(results.enumerated()), id: \.element.id) { idx, item in
                  let active = idx == selectedIndex
                  Button { onSelect(item) } label: {
                    HStack(spacing: 10) {
                      Image(systemName: item.symbol)
                        .font(.system(size: 13))
                        .foregroundStyle(active ? OutBuildTheme.signal : .secondary)
                        .frame(width: 18)
                      VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                          .font(.system(size: 13, weight: .medium))
                          .foregroundStyle(.primary)
                        Text(item.subtitle)
                          .font(.system(size: 11.5))
                          .foregroundStyle(.secondary)
                          .lineLimit(1)
                      }
                      Spacer()
                      Text(item.category)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                      active ? OutBuildTheme.signal.opacity(0.14) : Color.clear,
                      in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .id(item.id)
                }
              }
              .padding(8)
            }
            .frame(maxHeight: 310)
            .onChange(of: selectedIndex) { _, idx in
              if results.indices.contains(idx) {
                proxy.scrollTo(results[idx].id, anchor: .center)
              }
            }
          }
        }

        Divider().overlay(OutBuildTheme.hairline)

        HStack {
          Label(inProject ? activeProjectName : "Global", systemImage: "command")
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
          Spacer()
          HStack(spacing: 12) {
            Text("↵ Open")
            Text("↑↓ Navigate")
            Text("Esc Close")
          }
          .font(.system(size: 11))
          .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
      }
      .frame(width: 620)
      .outbuildFloatingGlassPanel(cornerRadius: 20)
    }
    .onAppear {
      if !inProject && scope == .currentProject { scope = .allProjects }
      selectedIndex = 0
      focused = true
    }
    .onChange(of: query) { _, _ in selectedIndex = 0 }
    .onChange(of: scope) { _, _ in selectedIndex = 0 }
    .onKeyPress(.upArrow) {
      if selectedIndex > 0 { selectedIndex -= 1 }
      return .handled
    }
    .onKeyPress(.downArrow) {
      if selectedIndex + 1 < results.count { selectedIndex += 1 }
      return .handled
    }
    .onKeyPress(.escape) {
      isPresented = false
      return .handled
    }
  }
}

struct PrototypeSettingsView: View {
  @AppStorage("dev.outbuild.proto.appearance") private var appearanceRaw = OutBuildTheme.AppearancePreference.system.rawValue
  @AppStorage("dev.outbuild.proto.showEvidence") private var showEvidence = true
  @AppStorage("dev.outbuild.proto.readingSize") private var readingSize = 18.0
  @AppStorage("dev.outbuild.proto.startup") private var startupGlobal = false

  var body: some View {
    TabView {
      Form {
        Section("Appearance") {
          Picker("Theme", selection: $appearanceRaw) {
            ForEach(OutBuildTheme.AppearancePreference.allCases) { mode in
              Text(mode.label).tag(mode.rawValue)
            }
          }
          .pickerStyle(.inline)
        }
        Section("Workspace") {
          Toggle("Open on Global Needs You at launch", isOn: $startupGlobal)
          Toggle("Show discussion margin beside Evidence notes", isOn: $showEvidence)
          Stepper("Document reading size · \(Int(readingSize)) pt", value: $readingSize, in: 14...22)
        }
        Section("OutBuild Core CLI") {
          LabeledContent("Executable", value: "~/.local/bin/outbuild")
          LabeledContent("Version", value: "1.1.1-rc.1.dev · dfc631c")
          LabeledContent("Catalog", value: "99 CLI paths · 46 MCP tools")
        }
      }
      .formStyle(.grouped)
      .tabItem { Label("General", systemImage: "gearshape") }

      Form {
        Section("Global Navigation") {
          LabeledContent("Global Home / Needs You", value: "⌘0")
          LabeledContent("Global Search", value: "⌘K")
          LabeledContent("CLI Command Catalog", value: "⌘⇧K")
          LabeledContent("Open Folder", value: "⌘O")
          LabeledContent("New Project", value: "⌘⇧N")
          LabeledContent("Settings", value: "⌘,")
        }
        Section("Project Review") {
          LabeledContent("Discussion, Evidence, Timeline", value: "⌘1, ⌘2, ⌘3")
          LabeledContent("Open Evidence Notes", value: "⌘E")
          LabeledContent("Back / Forward", value: "⌘[ / ⌘]")
          LabeledContent("Review Reply", value: "⌘Return")
        }
      }
      .formStyle(.grouped)
      .tabItem { Label("Shortcuts", systemImage: "keyboard") }

      VStack(spacing: 12) {
        OutwardFrameMark(size: 56, showTile: true)
        Text("OutBuild Workspace")
          .font(.title3.weight(.semibold))
        Text("Unified Native Prototype · macOS Liquid Glass")
          .font(.system(.caption, design: .monospaced))
          .foregroundStyle(.secondary)
      }
      .padding(24)
      .tabItem { Label("About", systemImage: "info.circle") }
    }
    .frame(width: 500, height: 420)
  }
}
