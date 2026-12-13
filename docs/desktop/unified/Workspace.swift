import AppKit
import SwiftUI

private let signal = OutBuildTheme.signal
private let requests = Request.samples
private let capture = ProcessInfo.processInfo.environment["WORKSPACE_WINDOW"]

private enum ProtoMenuAction {
  case home
  case search(PaletteScope)
  case openFolder
  case newProject
  case back
  case forward
}

@MainActor
private final class ProtoBridge: ObservableObject {
  var handler: ((ProtoMenuAction) -> Void)?
  func send(_ action: ProtoMenuAction) { handler?(action) }
}

private struct ProviderMark: View {
  let name: String
  var size: CGFloat = 20

  private static let artwork: [String: NSImage] = {
    var images = [String: NSImage]()
    for provider in Set(requests.map { $0.author.lowercased() }) {
      if let url = Bundle.main.url(
        forResource: provider, withExtension: "svg", subdirectory: "Agents"),
        let image = NSImage(contentsOf: url), image.isValid
      {
        images[provider] = image
      }
    }
    return images
  }()

  var body: some View {
    Group {
      if let image = Self.artwork[name.lowercased()] {
        Image(nsImage: image)
          .renderingMode(name.lowercased() == "codex" ? .template : .original)
          .resizable().scaledToFit().foregroundStyle(.primary)
          .padding(name == "OpenCode" ? size * 0.14 : 0)
          .background {
            if name == "OpenCode" {
              RoundedRectangle(cornerRadius: size * 0.2).fill(.black)
            }
          }
      } else {
        Image(systemName: name == "You" ? "person.fill" : "person.crop.circle")
          .foregroundStyle(signal)
      }
    }.frame(width: size, height: size).accessibilityHidden(true)
  }
}

@main
struct WorkspaceApp: App {
  private let bridge = ProtoBridge()
  @AppStorage("dev.outbuild.proto.appearance")
  private var appearanceRaw = OutBuildTheme.AppearancePreference.system.rawValue

  private var preferredScheme: ColorScheme? {
    if capture != nil {
      return ProcessInfo.processInfo.environment["LIGHT"] == "1" ? .light : .dark
    }
    return OutBuildTheme.AppearancePreference(rawValue: appearanceRaw)?.colorScheme
  }

  var body: some Scene {
    Window("OutBuild Workspace", id: "review") {
      Workspace(bridge: bridge)
        .frame(minWidth: 860, minHeight: 560)
        .preferredColorScheme(preferredScheme)
        .task {
          NSApp.activate(ignoringOtherApps: true)
          guard let file = capture else { return }
          try? await Task.sleep(for: .milliseconds(350))
          guard let window = NSApp.windows.first(where: { $0.canBecomeMain }) else { return }

          let env = ProcessInfo.processInfo.environment
          window.appearance = NSAppearance(named: env["LIGHT"] == "1" ? .aqua : .darkAqua)
          let width = Double(env["WIDTH"] ?? "") ?? 1280
          window.setFrame(
            NSRect(x: 42, y: 65, width: width, height: width < 950 ? 570 : 760), display: true)
          try? String(window.windowNumber).write(toFile: file, atomically: true, encoding: .utf8)
          try? await Task.sleep(for: .seconds(3))
          NSApp.terminate(nil)
        }
    }
    .defaultSize(width: 1270, height: 760)
    .windowStyle(.hiddenTitleBar)
    .windowBackgroundDragBehavior(.enabled)
    .commands {
      CommandMenu("Workspace") {
        Button("Global Home & Needs You") { bridge.send(.home) }
          .keyboardShortcut("0", modifiers: .command)
        Button("Search OutBuild…") { bridge.send(.search(.allProjects)) }
          .keyboardShortcut("k", modifiers: .command)
        Button("Find CLI Command…") { bridge.send(.search(.cli)) }
          .keyboardShortcut("k", modifiers: [.command, .shift])
        Divider()
        Button("Open Folder…") { bridge.send(.openFolder) }
          .keyboardShortcut("o", modifiers: .command)
        Button("Initialize New Project…") { bridge.send(.newProject) }
          .keyboardShortcut("n", modifiers: [.command, .shift])
        Divider()
        Button("Back") { bridge.send(.back) }
          .keyboardShortcut("[", modifiers: .command)
        Button("Forward") { bridge.send(.forward) }
          .keyboardShortcut("]", modifiers: .command)
      }
    }

    Settings {
      PrototypeSettingsView()
        .tint(signal)
        .preferredColorScheme(preferredScheme)
    }
  }
}

private struct Workspace: View {
  let bridge: ProtoBridge
  @State private var focus = false
  @State private var hoveredProject: Int?
  @State private var hoveredHome = false
  @State private var hoveredAdd = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @AppStorage("dev.outbuild.proto.showEvidence") private var showEvidence = true
  @AppStorage("dev.outbuild.proto.readingSize") private var readingSize = 18.0
  @AppStorage("dev.outbuild.proto.startup") private var startupGlobal = false

  @State private var compact = false
  @State private var showProjectSidebar = true
  @State private var positions = [Place: ScrollPosition]()
  @State private var h = History()
  @State private var projects = ProtoProject.initial
  @State private var approvals = SampleApproval.samples
  @State private var signingMode: SigningMode = .owner

  @State private var drafts = [Int: String]()
  @State private var sent = [Int: [String]]()
  @State private var confirm = false
  @State private var searching = false
  @State private var paletteScope: PaletteScope = .currentProject
  @State private var query = ""
  @State private var margin = false
  @State private var authoring = false

  @State private var showAddMenu = false
  @State private var showNewProjectSheet = false
  @State private var locateTarget: ProtoProject?
  @State private var selectedCommand: SampleCLICommand?
  @State private var notice: String?

  private var p: Place { h.here }
  private var currentProject: ProtoProject {
    projects.first(where: { $0.id == p.project }) ?? projects[0]
  }
  private var r: Request {
    requests.indices.contains(p.id) ? requests[p.id] : requests[0]
  }
  private var accent: Color { signal }
  private var paper: Color { OutBuildTheme.editorialCanvas }
  private var railProjects: [ProtoProject] {
    projects.filter { !$0.isMissing && !$0.isRemoved }
  }
  private var missingProjectsCount: Int {
    projects.filter { $0.isMissing && !$0.isRemoved }.count
  }
  private var globalAttentionCount: Int {
    let pendingApprovals = approvals.filter { $0.status == "PENDING" }.count
    let activeReviews = projects.filter { !$0.isMissing && !$0.isRemoved && !$0.isEmptyProject }
      .reduce(0) { sum, proj in sum + requests.filter { $0.id / 2 == proj.id }.count }
    return pendingApprovals + activeReviews + missingProjectsCount
  }
  private var group: [Request] {
    currentProject.isEmptyProject ? [] : requests.filter { $0.id / 2 == p.project }
  }
  private var draft: Binding<String> {
    let id = p.id
    return Binding(get: { drafts[id] ?? "" }, set: { drafts[id] = $0 })
  }

  private var windowTitle: String {
    if h.isGlobal { return "OutBuild" }
    return currentProject.name
  }

  private var windowSubtitle: String {
    if h.isGlobal {
      let activeCount = railProjects.count
      return "\(activeCount) \(activeCount == 1 ? "workspace" : "workspaces")"
    }
    if currentProject.isEmptyProject { return currentProject.modeLabel }
    return r.title
  }

  var body: some View {
    ZStack {
      HStack(spacing: 0) {
        projectRail
        Divider().opacity(0.35)

        if !h.isGlobal && showProjectSidebar {
          library
            .frame(width: 244)
            .background { RailGlassSurface().ignoresSafeArea(.container, edges: .top) }
          Divider().opacity(0.35)
        }

        VStack(spacing: 0) {
          Group {
            if h.isGlobal {
              globalStage
            } else {
              GeometryReader { geo in
                Group {
                  if currentProject.isEmptyProject {
                    EmptyProjectWelcomeView(
                      project: currentProject,
                      canMutate: signingMode.canMutate,
                      onActionNotice: { showToast($0) }
                    )
                  } else {
                    switch p.page {
                    case .discussion:
                      VStack(spacing: 0) {
                        scroll { conversation.frame(maxWidth: 660).padding(38).frame(maxWidth: .infinity) }
                        composer
                      }
                    case .document: notebook(geo.size.width)
                    case .task: timeline(geo.size.width)
                    case .agent: profile
                    }
                  }
                }
                .frame(width: geo.size.width, height: geo.size.height)
              }
              .safeAreaInset(edge: .top, spacing: 0) {
                projectFloatingTopBar
              }
              .background(paper)
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)

          if let notice {
            HStack(spacing: 8) {
              Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(OutBuildTheme.verified)
              Text(notice)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
              Button { self.notice = nil } label: {
                Image(systemName: "xmark")
                  .font(.system(size: 10, weight: .semibold))
                  .foregroundStyle(.secondary)
              }
              .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
          }
        }
      }
      .tint(signal)
      .onGeometryChange(for: Bool.self) { $0.size.width < 1060 } action: { compact = $0 }
      .onChange(of: p) {
        focus = false
        margin = false
      }
      .background {
        Group {
          Button("Discussion") { h.visit(.discussion) }.keyboardShortcut("1")
          Button("Evidence") { h.visit(.document) }.keyboardShortcut("2")
          Button("Timeline") { h.visit(.task) }.keyboardShortcut("3")
          Button("Open Notes") { h.visit(.document) }.keyboardShortcut("e")
        }.hidden()
      }

      if searching {
        GlobalCommandPaletteOverlay(
          isPresented: $searching,
          scope: $paletteScope,
          query: $query,
          inProject: !h.isGlobal && !currentProject.isEmptyProject,
          activeProjectName: currentProject.name,
          entries: buildPaletteEntries(),
          onSelect: handlePaletteSelection
        )
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
        .zIndex(20)
      }
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: searching)
    .onAppear {
      bridge.handler = handleMenuAction
    }
    .task {
      if capture == nil && startupGlobal {
        h.enterGlobal(.attention)
      }
      if capture != nil && ProcessInfo.processInfo.environment["CHECK_DRAFT"] == "1" {
        draft.wrappedValue = "Remember this draft"
        h.visit(.document)
        h.visit(.task)
        h.resume(1)
        precondition(draft.wrappedValue.isEmpty)
        h.resume(0)
        precondition(p.page == .task && draft.wrappedValue == "Remember this draft")
        h.back()
        precondition(p.project == 0 && p.page == .document)
        h = History()
        drafts.removeAll()
      }
      if capture != nil && ProcessInfo.processInfo.environment["SECOND_PROJECT"] == "1" {
        h.resume(1)
      }
      if capture != nil, let value = ProcessInfo.processInfo.environment["PAGE"],
        let page = Page(rawValue: value)
      {
        if page == .task { h.visit(.document) }
        h.visit(page)
      }
      if capture != nil && ProcessInfo.processInfo.environment["GLOBAL"] == "1" {
        let gp = ProcessInfo.processInfo.environment["GLOBAL_PAGE"].flatMap(GlobalPage.init(rawValue:)) ?? .attention
        h.enterGlobal(gp)
      }
      if capture != nil && ProcessInfo.processInfo.environment["OPEN_PALETTE"] == "1" {
        if ProcessInfo.processInfo.environment["PALETTE_SCOPE"] == "cli" {
          paletteScope = .cli
        } else {
          paletteScope = .allProjects
        }
        searching = true
      }
    }
    .sheet(isPresented: $showNewProjectSheet) {
      NewProjectSheet(isPresented: $showNewProjectSheet) { name, path, mode in
        let newID = h.addProject()
        let created = ProtoProject(
          id: newID,
          name: name,
          monogram: ProtoProject.makeMonogram(from: name),
          path: path,
          modeLabel: mode,
          eventCount: 1,
          isEmptyProject: true
        )
        projects.append(created)
        h.resume(newID)
        showToast("Initialized project \(name)")
      }
    }
    .sheet(item: $locateTarget) { target in
      LocateProjectSheet(
        project: target,
        isPresented: Binding(get: { locateTarget != nil }, set: { if !$0 { locateTarget = nil } })
      ) { newPath in
        relocateProject(target, to: newPath)
      }
    }
    .sheet(item: $selectedCommand) { command in
      CLICommandPreviewSheet(
        command: command,
        activeProjectName: h.isGlobal ? "All Projects" : currentProject.name,
        signingMode: signingMode,
        isPresented: Binding(get: { selectedCommand != nil }, set: { if !$0 { selectedCommand = nil } })
      ) { message in
        showToast(message)
      }
    }
    .sheet(isPresented: $authoring) {
      VStack(alignment: .leading, spacing: 16) {
        Text(currentProject.name + "  /  " + r.title).foregroundStyle(.secondary)
        Text("Reply to " + r.author).font(.title2.bold())
        TextEditor(text: draft).font(.body).padding(8).background(
          paper, in: RoundedRectangle(cornerRadius: 9))
        HStack {
          Button("Keep Draft") { authoring = false }.keyboardShortcut(.cancelAction)
          Spacer()
          Button("Review Reply…") { confirm = true }.disabled(empty || !signingMode.canMutate)
        }
      }.padding(24).frame(width: 470, height: 300).alert(
        "Send sample reply?", isPresented: $confirm
      ) {
        actions
      } message: {
        receipt
      }
    }
  }

  private var globalStage: some View {
    GlobalHomeView(
      projects: projects,
      requests: requests,
      approvals: $approvals,
      signingMode: $signingMode,
      currentProjectID: p.project,
      isInGlobalMode: h.isGlobal,
      providerMark: { name, size in AnyView(ProviderMark(name: name, size: size)) },
      onOpenRequest: { projectID, reqID, page in
        h.openFromGlobal(project: projectID, id: reqID, page: page)
      },
      onOpenProject: { id in h.resume(id) },
      onRelocateSuggested: { proj in
        if let candidate = proj.suggestedPath {
          relocateProject(proj, to: candidate)
        }
      },
      onLocateProject: { proj in locateTarget = proj },
      onSimulateMove: { proj in simulateFolderMoved(proj) },
      onRemoveProject: { proj in removeProject(proj) },
      onOpenCLICatalog: { openPalette(scope: .cli) },
      onOpenFolder: { openFolderPicker() },
      onNewProject: { showNewProjectSheet = true },
      onOpenSearch: { openPalette(scope: .allProjects) },
      onSelectCLICommand: { selectedCommand = $0 }
    )
  }

  private var projectFloatingTopBar: some View {
    HStack(spacing: 12) {
      GlassEffectContainer(spacing: 10) {
        HStack(spacing: 10) {
          HStack(spacing: 2) {
            if !showProjectSidebar {
              Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                  showProjectSidebar = true
                }
              } label: {
                Image(systemName: "sidebar.left")
                  .font(.system(size: 13.5, weight: .medium))
                  .frame(width: 30, height: 28)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .help("Show Project Sidebar")
              .accessibilityLabel("Show Project Sidebar")

              Divider().frame(height: 14).padding(.horizontal, 2)
            }

            Button { h.back() } label: {
              Image(systemName: "chevron.backward")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!h.canGoBack)
            .help("Back (⌘[)")
            .accessibilityLabel("Back")

            Button { h.forward() } label: {
              Image(systemName: "chevron.forward")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!h.canGoForward)
            .help("Forward (⌘])")
            .accessibilityLabel("Forward")
          }
          .padding(.horizontal, 6)
          .padding(.vertical, 3)
          .outbuildFloatingGlassCapsule()
        }
      }

      if !compact {
        VStack(alignment: .leading, spacing: 1) {
          Text(currentProject.name)
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
          Text(currentProject.isEmptyProject ? currentProject.modeLabel : r.title)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }

      Spacer(minLength: 8)

      if !currentProject.isEmptyProject {
        if compact {
          Menu(sectionName, systemImage: p.page.symbol) {
            destinations
          }
          .labelStyle(.titleAndIcon)
          .menuStyle(.borderlessButton)
          .fixedSize()
          .padding(.horizontal, 12)
          .padding(.vertical, 6)
          .outbuildFloatingGlassCapsule()
        } else {
          HStack(spacing: 2) {
            ForEach([Page.discussion, .document, .task], id: \.self) { tab in
              let active = p.page == tab
              Button {
                h.visit(tab)
              } label: {
                Text(tab == .task ? "Timeline" : tab.rawValue)
                  .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                  .foregroundStyle(active ? .primary : .secondary)
                  .padding(.horizontal, 12)
                  .padding(.vertical, 6)
                  .background(
                    active ? Color.primary.opacity(0.11) : Color.clear,
                    in: Capsule()
                  )
                  .contentShape(Capsule())
              }
              .buttonStyle(.plain)
            }
            if p.page == .agent {
              Text("Agent")
                .font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.11), in: Capsule())
            }
          }
          .padding(3)
          .outbuildFloatingGlassCapsule()
        }
      }

      Spacer(minLength: 8)

      Button {
        openPalette(scope: .currentProject)
      } label: {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 13.5, weight: .medium))
          .frame(width: 34, height: 34)
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .outbuildFloatingGlassCapsule()
      .help("Search OutBuild (⌘K)")
      .accessibilityLabel("Search OutBuild")
    }
    .padding(.horizontal, 20)
    .padding(.top, 12)
    .padding(.bottom, 8)
  }

  private var sectionName: String { p.page == .task ? "Timeline" : p.page.rawValue }
  @ViewBuilder private var destinations: some View {
    Button("Discussion") { h.visit(.discussion) }
    Button("Evidence") { h.visit(.document) }
    Button("Timeline") { h.visit(.task) }
    Button(r.author + "’s Profile") { h.visit(.agent) }
  }

  private func scroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    let key = p
    return ScrollView { content() }
      .outbuildScrollEdge(.top)
      .scrollPosition(
        Binding(get: { positions[key] ?? ScrollPosition() }, set: { positions[key] = $0 })
      )
      .id(key)
  }

  private var projectRail: some View {
    VStack(spacing: 0) {
      ScrollView(.vertical) {
        VStack(spacing: 10) {
          // Top Global OutBuild Home Icon (⌘0)
          let homeSelected = h.isGlobal
          let homeShape = RoundedRectangle(
            cornerRadius: homeSelected || hoveredHome ? 14 : 22, style: .continuous)
          Button {
            h.enterGlobal()
          } label: {
            ZStack(alignment: .leading) {
              ZStack(alignment: .topTrailing) {
                OutwardFrameMark(size: 28, showTile: false)
                  .frame(width: 44, height: 44)
                  .background(
                    homeSelected || hoveredHome
                      ? signal.opacity(homeSelected ? 0.16 : 0.09)
                      : Color(nsColor: .controlBackgroundColor),
                    in: homeShape
                  )
                  .clipShape(homeShape)
                  .overlay(
                    homeShape.strokeBorder(
                      homeSelected ? signal.opacity(0.45) : OutBuildTheme.hairline)
                  )
                if globalAttentionCount > 0 {
                  Circle()
                    .fill(missingProjectsCount > 0 ? OutBuildTheme.halted : signal)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                    .offset(x: 2, y: -2)
                }
              }
              .frame(width: 76)

              Capsule().fill(Color.primary)
                .frame(width: 4, height: homeSelected ? 32 : hoveredHome ? 15 : 0)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help("OutBuild Home & All Projects (⌘0)")
          .accessibilityLabel("OutBuild Global Home")
          .accessibilityAddTraits(homeSelected ? .isSelected : [])
          .onHover { inside in hoveredHome = inside }
          .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredHome)
          .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: homeSelected)

          Rectangle()
            .fill(OutBuildTheme.hairline)
            .frame(width: 30, height: 1)
            .padding(.vertical, 2)

          // Active Project Monogram Tiles (Neutral + Single Global Signal Accent)
          ForEach(railProjects) { proj in
            let selected = !h.isGlobal && proj.id == p.project
            let hovered = hoveredProject == proj.id
            Button {
              h.resume(proj.id)
            } label: {
              ZStack(alignment: .leading) {
                ProjectMonogramTile(
                  monogram: proj.monogram,
                  selected: selected,
                  hovered: hovered,
                  size: 44
                )
                .frame(width: 76)

                Capsule().fill(Color.primary)
                  .frame(width: 4, height: selected ? 32 : hovered ? 15 : 0)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(proj.name)
            .accessibilityLabel(proj.name)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .onHover { inside in
              if inside { hoveredProject = proj.id } else if hovered { hoveredProject = nil }
            }
            .contextMenu {
              Button("Open \(proj.name)") { h.resume(proj.id) }
              Button("Simulate Folder Moved") { simulateFolderMoved(proj) }
              Divider()
              Button("Remove from OutBuild…", role: .destructive) { removeProject(proj) }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected)
          }

          // "+" Open / Initialize Project Button
          let addShape = RoundedRectangle(cornerRadius: hoveredAdd ? 14 : 22, style: .continuous)
          Button {
            showAddMenu.toggle()
          } label: {
            Image(systemName: "plus")
              .font(.system(size: 16, weight: .semibold))
              .foregroundStyle(hoveredAdd ? signal : .secondary)
              .frame(width: 44, height: 44)
              .background(
                hoveredAdd ? signal.opacity(0.12) : Color.primary.opacity(0.045),
                in: addShape
              )
              .overlay(addShape.strokeBorder(OutBuildTheme.hairline))
              .frame(width: 76)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help("Open or Initialize Project")
          .accessibilityLabel("Add Project")
          .onHover { inside in hoveredAdd = inside }
          .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredAdd)
          .popover(isPresented: $showAddMenu, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 4) {
              Button {
                showAddMenu = false
                openFolderPicker()
              } label: {
                Label("Open Folder… (⌘O)", systemImage: "folder")
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 8).padding(.vertical, 6)
                  .contentShape(Rectangle())
              }.buttonStyle(.plain)

              Button {
                showAddMenu = false
                showNewProjectSheet = true
              } label: {
                Label("New Project… (⌘⇧N)", systemImage: "folder.badge.plus")
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 8).padding(.vertical, 6)
                  .contentShape(Rectangle())
              }.buttonStyle(.plain)
              .disabled(!signingMode.canMutate)

              Divider().overlay(OutBuildTheme.hairline)

              Button {
                showAddMenu = false
                h.enterGlobal(.projects)
              } label: {
                Label("Manage All Projects… (⌘0)", systemImage: "square.grid.2x2")
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 8).padding(.vertical, 6)
                  .contentShape(Rectangle())
              }.buttonStyle(.plain)
            }
            .padding(8)
            .frame(width: 220)
          }
        }
        .padding(.top, 42)
        .padding(.bottom, 12)
      }
      .scrollIndicators(.hidden)

      Divider().frame(width: 30)

      RailIdentityButton(signingMode: $signingMode, accent: signal)

      SettingsLink {
        Image(systemName: "gearshape")
          .font(.system(size: 16))
          .foregroundStyle(.secondary)
          .frame(width: 44, height: 34)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("Settings (⌘,)")
      .accessibilityLabel("App Settings")
      .padding(.bottom, 10)
    }
    .frame(width: 76)
    .background { RailGlassSurface().ignoresSafeArea(.container, edges: .top) }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Projects")
  }

  private var library: some View {
    VStack(spacing: 0) {
      HStack(alignment: .center, spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text(currentProject.name)
            .font(.system(size: 17, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
          Text(currentProject.modeLabel)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button {
          withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            showProjectSidebar = false
          }
        } label: {
          Image(systemName: "sidebar.left")
            .font(.system(size: 14))
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Hide Project Sidebar")
        .accessibilityLabel("Hide Project Sidebar")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .padding(.top, 14)
      .padding(.bottom, 12)

      Divider().padding(.horizontal, 16)

      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if currentProject.isEmptyProject {
            Text("Project Initialized")
              .font(.callout.weight(.semibold))
              .foregroundStyle(.secondary)
            Text("No discussions, documents, or agents yet. Choose a starter card to set up this project.")
              .font(.caption)
              .foregroundStyle(.secondary)
          } else {
            Text("Discussions").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(group) { item in
              Button {
                h.visit(.discussion, item.id)
              } label: {
                HStack(spacing: 10) {
                  ProviderMark(name: item.author, size: 19)
                  VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.body.weight(.medium))
                    Text(item.author + (drafts[item.id, default: ""].isEmpty ? "" : " · Draft"))
                      .font(.caption).foregroundStyle(.secondary)
                  }
                  Spacer()
                }.padding(9).background(
                  p.id == item.id ? accent.opacity(0.14) : .clear,
                  in: RoundedRectangle(cornerRadius: 10)
                ).contentShape(Rectangle())
              }.buttonStyle(.plain)
            }
            Divider().padding(.vertical, 4)
            Text("Documents").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(group) { item in
              Button {
                h.visit(.document, item.id)
              } label: {
                Label(item.report, systemImage: "doc.text").foregroundStyle(
                  p.page == .document && p.id == item.id ? accent : .primary
                ).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
              }.buttonStyle(.plain)
            }
            Text("Agents").font(.callout.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 12)
            ForEach(group) { item in
              Button {
                h.visit(.agent, item.id)
              } label: {
                HStack(spacing: 10) {
                  ProviderMark(name: item.author, size: 18)
                  Text(item.author)
                  Spacer()
                }.foregroundStyle(p.page == .agent && p.id == item.id ? accent : .primary)
                  .contentShape(Rectangle())
              }.buttonStyle(.plain)
            }
          }
        }.padding(16)
      }
      .outbuildScrollEdge(.top)
      .id(p.project)
    }
  }

  private func link(_ page: Page, _ title: String) -> some View {
    Button {
      margin = false
      h.visit(page)
    } label: {
      Label(title, systemImage: page.symbol)
    }.buttonStyle(.link)
  }

  private func byline(_ name: String, _ time: String) -> some View {
    HStack(spacing: 9) {
      ProviderMark(name: name, size: 24)
      Text(name).font(.headline)
      Text(time).font(.callout).foregroundStyle(.secondary)
    }
  }

  private func post(_ name: String, _ time: String, _ body: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      byline(name, time)
      Text(body).font(.system(size: 16)).lineSpacing(4).textSelection(.enabled)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private var conversation: some View {
    VStack(alignment: .leading, spacing: 26) {
      VStack(alignment: .leading, spacing: 10) {
        Text(r.title).font(.system(size: 32, weight: .bold))
        HStack(spacing: 10) {
          Button {
            h.visit(.agent)
          } label: {
            byline(r.author, "requested your review")
          }.buttonStyle(.plain)
          Spacer()
          link(.task, "Timeline")
        }
      }
      Divider()
      post("You", "9:16 AM", r.context)
      post(r.author, "9:42 AM", r.update)
      Button {
        h.visit(.document)
      } label: {
        HStack(spacing: 13) {
          Image(systemName: "doc.text.fill").font(.title).foregroundStyle(accent)
          VStack(alignment: .leading, spacing: 4) {
            Text(r.report).font(.headline)
            Text("Review notes · Version 3").foregroundStyle(.secondary)
          }
          Spacer()
          Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
        }.padding(16).background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
      }.buttonStyle(.plain)
      HStack(alignment: .top, spacing: 12) {
        RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 3)
        Text(r.question).font(.system(size: 16, weight: .medium)).lineSpacing(4)
      }.fixedSize(horizontal: false, vertical: true)
      replies
    }
  }

  private var replies: some View {
    ForEach(Array((sent[p.id] ?? []).enumerated()), id: \.offset) { entry in
      post("You", "Sample reply", entry.element)
    }
  }

  private var empty: Bool {
    draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var receipt: Text {
    Text(
      currentProject.name + " · You → " + r.author + "\n" + r.title + "\n\n" + draft.wrappedValue
        + "\n\nThis stays in the sample app.")
  }

  @ViewBuilder private var actions: some View {
    Button("Keep Editing", role: .cancel) {}
    Button("Simulate Send") {
      sent[p.id, default: []].append(draft.wrappedValue)
      drafts[p.id] = ""
      authoring = false
      h.visit(.discussion)
    }
  }

  private var composer: some View {
    Group {
      if signingMode.canMutate {
        HStack(alignment: .bottom, spacing: 15) {
          TextField("Reply to " + r.author + "…", text: draft, axis: .vertical).lineLimit(2...5)
            .textFieldStyle(.plain).font(.system(size: 15))
          Button("Review Reply", systemImage: "arrow.up") { confirm = true }
            .keyboardShortcut(.return, modifiers: .command).labelStyle(.iconOnly)
            .buttonStyle(.glassProminent).disabled(empty)
        }
      } else {
        HStack(spacing: 10) {
          Image(systemName: "eye")
            .foregroundStyle(.secondary)
          Text("Read-Only View — switch back to You in the sidebar footer to send replies.")
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
          Spacer()
        }
      }
    }
    .padding(16)
    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18))
    .frame(maxWidth: 660).padding(.horizontal, 32).padding(.vertical, 18)
    .alert("Send sample reply?", isPresented: $confirm) {
      actions
    } message: {
      receipt
    }
  }

  private var report: some View {
    VStack(alignment: .leading, spacing: 23) {
      Label("Review notes   /   Version 3", systemImage: "doc.text")
        .foregroundStyle(accent).font(.headline)
      Text(r.report).font(.system(size: 36, weight: .semibold, design: .serif))
      byline(r.author, "Updated at 9:42 AM")
      Divider()
      Text("What changed").font(.title2.bold())
      Text(r.finding).font(.system(size: readingSize, design: .serif)).lineSpacing(7).textSelection(.enabled)
      Text("Still to check").font(.title2.bold())
      Text(r.next).font(.system(size: readingSize, design: .serif)).lineSpacing(7).textSelection(.enabled)
    }
  }

  private var notes: some View {
    VStack(alignment: .leading, spacing: 21) {
      Text("Discussion").font(.title2.bold())
      post("You", "9:16 AM", r.context)
      post(r.author, "9:42 AM", r.question)
      replies
      Button(empty ? "Reply…" : "Continue Draft…", systemImage: "arrowshape.turn.up.left") {
        margin = false
        authoring = true
      }
      .buttonStyle(.glass)
      .disabled(!signingMode.canMutate)
      Divider()
      link(.task, "View Timeline")
      link(.agent, r.author + "’s Profile")
    }
  }

  private func notebook(_ width: CGFloat) -> some View {
    let wide = width >= 855
    return VStack(spacing: 0) {
      HStack {
        link(.discussion, "Back to Discussion")
        Spacer()
        if !wide {
          Button("Peek at Replies", systemImage: "bubble.left.and.bubble.right") { margin = true }
            .popover(isPresented: $margin) {
              ScrollView { notes.padding(22) }.frame(width: 330, height: 355)
            }
        } else if showEvidence {
          Button(focus ? "Show Discussion" : "Focus on Notes", systemImage: "sidebar.right") {
            focus.toggle()
          }.buttonStyle(.glass)
        }
      }.padding(.horizontal, 30).padding(.vertical, 14)
      scroll {
        HStack(alignment: .top, spacing: 30) {
          report.padding(36).frame(maxWidth: 715, alignment: .leading)
            .background(paper, in: RoundedRectangle(cornerRadius: 14))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
          if wide && showEvidence && !focus {
            notes.frame(width: min(300, width * 0.275)).padding(.top, 22)
          }
        }.padding(.horizontal, 30).padding(.vertical, 16).frame(maxWidth: .infinity)
      }
    }.background(Color(nsColor: .windowBackgroundColor))
  }

  private var profile: some View {
    scroll {
      VStack(alignment: .leading, spacing: 26) {
        HStack(spacing: 20) {
          ProviderMark(name: r.author, size: 58)
          VStack(alignment: .leading, spacing: 5) {
            Text(r.author).font(.largeTitle.bold())
            Text("Agent in " + currentProject.name).foregroundStyle(.secondary)
          }
        }
        Divider()
        Text("Latest activity").font(.title2.bold())
        trail
        link(.discussion, "Open Discussion")
      }.frame(maxWidth: 620, alignment: .leading).padding(40).frame(maxWidth: .infinity)
    }
  }

  private func event(
    _ target: Page, _ time: String, _ title: String, _ text: String, last: Bool = false
  ) -> some View {
    HStack(alignment: .top, spacing: 16) {
      VStack(spacing: 8) {
        Image(systemName: target.symbol).font(.title3).foregroundStyle(
          target == .discussion ? accent : .secondary
        ).frame(width: 26)
        if !last { Rectangle().fill(.quaternary).frame(width: 1, height: 52) }
      }
      VStack(alignment: .leading, spacing: 6) {
        Text(time).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        Text(title).font(.system(size: 16, weight: .semibold))
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
      if target != p.page {
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
      }
    }.contentShape(Rectangle())
      .modifier(EventLink(active: target != p.page, action: { h.visit(target) }))
  }

  private var trail: some View {
    VStack(alignment: .leading, spacing: 14) {
      ForEach(Array((sent[p.id] ?? []).reversed().enumerated()), id: \.offset) { reply in
        event(.discussion, "Sample reply", "You replied", reply.element)
      }
      event(
        .discussion, "9:45 AM", "Review requested", r.author + " asked you to review the changes.")
      event(.document, "9:42 AM", "Notes revised", r.report + " · Version 3")
      event(.task, "9:20 AM", "Work started", r.title)
      event(.agent, "9:10 AM", r.author + " joined", currentProject.name, last: true)
    }
  }

  private var decision: some View {
    VStack(alignment: .leading, spacing: 22) {
      byline(r.author, "9:45 AM")
      Text(r.question).font(.system(size: 22, weight: .medium, design: .serif)).lineSpacing(4)
      Divider()
      Text("Next step").font(.headline)
      Text(r.next).font(.system(size: 15)).lineSpacing(4)
      link(.document, r.report)
      Button(
        empty ? "Reply to " + r.author : "Continue Draft", systemImage: "arrowshape.turn.up.left"
      ) { authoring = true }
      .buttonStyle(.glassProminent)
      .tint(accent)
      .disabled(!signingMode.canMutate)
    }.padding(28).background(paper, in: RoundedRectangle(cornerRadius: 18))
  }

  private func timeline(_ width: CGFloat) -> some View {
    scroll {
      VStack(alignment: .leading, spacing: 26) {
        VStack(alignment: .leading, spacing: 10) {
          Label("In review", systemImage: "clock").foregroundStyle(accent).font(.headline)
          Text(r.title).font(.system(size: 32, weight: .bold))
        }
        let layout =
          width > 800
          ? AnyLayout(HStackLayout(alignment: .top, spacing: 36))
          : AnyLayout(VStackLayout(alignment: .leading, spacing: 26))
        layout {
          VStack(alignment: .leading, spacing: 20) {
            Text("Today").font(.title2.bold())
            trail
          }.frame(maxWidth: .infinity, alignment: .leading)
          decision.frame(maxWidth: width > 800 ? width * 0.42 : .infinity, alignment: .leading)
        }
      }.padding(36).frame(maxWidth: 1040, alignment: .leading).frame(maxWidth: .infinity)
    }.background(accent.opacity(0.055)).background(Color(nsColor: .windowBackgroundColor))
  }

  // MARK: - Actions & Helpers

  private func handleMenuAction(_ action: ProtoMenuAction) {
    switch action {
    case .home:
      h.enterGlobal()
    case .search(let scope):
      openPalette(scope: scope)
    case .openFolder:
      openFolderPicker()
    case .newProject:
      if signingMode.canMutate { showNewProjectSheet = true }
    case .back:
      h.back()
    case .forward:
      h.forward()
    }
  }

  private func openPalette(scope: PaletteScope) {
    query = ""
    paletteScope = scope
    searching = true
  }

  private func buildPaletteEntries() -> [PaletteEntry] {
    var list = [PaletteEntry]()
    list.append(
      PaletteEntry(
        id: "global:home",
        category: "Global",
        title: "OutBuild Home",
        subtitle: "Cross-project Needs You, Workspaces, and Identity & CLI (⌘0)",
        symbol: "house",
        destination: .global(.attention)
      ))
    list.append(
      PaletteEntry(
        id: "action:open-folder",
        category: "Global · Action",
        title: "Open OutBuild Folder…",
        subtitle: "Browse macOS Finder for a project folder (⌘O)",
        symbol: "folder",
        destination: .openFolder
      ))
    list.append(
      PaletteEntry(
        id: "action:new-project",
        category: "Global · Action",
        title: "Initialize New Project…",
        subtitle: "Create a new workspace project in the rail (⌘⇧N)",
        symbol: "folder.badge.plus",
        destination: .newProject
      ))

    for proj in railProjects {
      list.append(
        PaletteEntry(
          id: "proj:\(proj.id)",
          category: "\(proj.name) · Project",
          title: proj.name,
          subtitle: "\(proj.path) · \(proj.modeLabel)",
          symbol: "folder",
          destination: .project(proj.id)
        ))
      if !proj.isEmptyProject {
        for item in requests.filter({ $0.id / 2 == proj.id }) {
          for page in [Page.discussion, .document, .task, .agent] {
            let title = page == .agent ? item.author : page == .document ? item.report : item.title
            let sectionLabel = page == .task ? "Timeline" : page.rawValue
            list.append(
              PaletteEntry(
                id: "req:\(proj.id):\(item.id):\(page.rawValue)",
                category: "\(proj.name) · \(sectionLabel)",
                title: title,
                subtitle: item.author + " · " + item.title,
                symbol: page.symbol,
                destination: .request(project: proj.id, id: item.id, page: page)
              ))
          }
        }
      }
    }

    for cmd in SampleCLICommand.catalog {
      list.append(
        PaletteEntry(
          id: "cli:\(cmd.id)",
          category: "CLI · \(cmd.category)",
          title: cmd.path,
          subtitle: cmd.summary,
          symbol: "terminal",
          destination: .cli(cmd)
        ))
    }
    return list
  }

  private func handlePaletteSelection(_ entry: PaletteEntry) {
    searching = false
    switch entry.destination {
    case .global(let gp):
      h.enterGlobal(gp)
    case .project(let pid):
      h.resume(pid)
    case .request(let pid, let rid, let page):
      h.openFromGlobal(project: pid, id: rid, page: page)
    case .cli(let cmd):
      selectedCommand = cmd
    case .newProject:
      showNewProjectSheet = true
    case .openFolder:
      openFolderPicker()
    }
  }

  private func openFolderPicker() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.prompt = "Open OutBuild Project"
    if panel.runModal() == .OK, let url = panel.url {
      let folderName = url.lastPathComponent
      let id = h.addProject()
      let opened = ProtoProject(
        id: id,
        name: folderName,
        monogram: ProtoProject.makeMonogram(from: folderName),
        path: url.path,
        modeLabel: "Personal · Opened",
        eventCount: 0,
        isEmptyProject: true
      )
      projects.append(opened)
      h.resume(id)
      showToast("Opened \(folderName)")
    }
  }

  private func relocateProject(_ proj: ProtoProject, to newPath: String) {
    guard let idx = projects.firstIndex(where: { $0.id == proj.id }) else { return }
    projects[idx].path = newPath
    projects[idx].isMissing = false
    projects[idx].suggestedPath = nil
    showToast("Relocated \(proj.name) to \(newPath)")
  }

  private func simulateFolderMoved(_ proj: ProtoProject) {
    guard let idx = projects.firstIndex(where: { $0.id == proj.id }) else { return }
    projects[idx].isMissing = true
    projects[idx].suggestedPath = proj.path + "-Relocated"
    if !h.isGlobal && p.project == proj.id {
      h.enterGlobal(.projects)
    }
    showToast("Simulated folder move for \(proj.name)")
  }

  private func removeProject(_ proj: ProtoProject) {
    guard let idx = projects.firstIndex(where: { $0.id == proj.id }) else { return }
    projects[idx].isRemoved = true
    h.removeProject(proj.id)
    showToast("Removed \(proj.name) from OutBuild on this Mac")
  }

  private func showToast(_ text: String) {
    notice = text
  }
}

private struct EventLink: ViewModifier {
  let active: Bool
  let action: () -> Void
  func body(content: Content) -> some View {
    if active { Button(action: action) { content }.buttonStyle(.plain) } else { content }
  }
}
