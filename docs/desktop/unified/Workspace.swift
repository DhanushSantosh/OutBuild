import AppKit
import SwiftUI

private let signal = OutBuildTheme.signal
private let requests = Request.samples
private let capture = ProcessInfo.processInfo.environment["WORKSPACE_WINDOW"]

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
  var body: some Scene {
    Window("OutBuild Workspace", id: "review") {
      Workspace()
        .frame(minWidth: 820, minHeight: 540)
        .task {
          NSApp.activate(ignoringOtherApps: true)
          guard let file = capture else { return }
          try? await Task.sleep(for: .milliseconds(300))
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
    }.defaultSize(width: 1270, height: 760).windowToolbarStyle(.unified)
  }
}

private struct Workspace: View {
  @State private var focus = false
  @State private var hoveredProject: Int?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var compact = false
  @State private var positions = [Place: ScrollPosition]()
  @State private var h = History()
  @State private var drafts = [Int: String]()
  @State private var sent = [Int: [String]]()
  @State private var confirm = false
  @State private var searching = false
  @State private var query = ""
  @State private var margin = false
  @State private var authoring = false
  private var p: Place { h.here }
  private var r: Request { requests[p.id] }
  private var accent: Color { p.project == 0 ? signal : OutBuildTheme.auroraIndigo }
  private var paper: Color { OutBuildTheme.editorialCanvas }
  private var group: [Request] { requests.filter { $0.id / 2 == p.project } }
  private var draft: Binding<String> {
    let id = p.id
    return Binding(get: { drafts[id] ?? "" }, set: { drafts[id] = $0 })
  }
  var body: some View {

    NavigationSplitView {
      HStack(spacing: 0) {
        projectRail
        Divider()
        library
      }.navigationSplitViewColumnWidth(min: 276, ideal: 306, max: 355)
    } detail: {
      GeometryReader { geo in
        Group {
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
        }.frame(width: geo.size.width, height: geo.size.height)
      }.background(paper)
    }
    .navigationSplitViewStyle(.balanced)
    .onGeometryChange(for: Bool.self) {
      $0.size.width < 1060
    } action: {
      compact = $0
    }
    .onChange(of: p) {
      focus = false
      margin = false
    }
    .task {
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
    }
    .navigationTitle(p.name)
    .navigationSubtitle(r.title)
    .toolbar {
      ToolbarItemGroup(placement: .navigation) {
        Button("Back", systemImage: "chevron.backward") { h.back() }.disabled(!h.canGoBack)
          .keyboardShortcut("[")
        Button("Forward", systemImage: "chevron.forward") { h.forward() }.disabled(!h.canGoForward)
          .keyboardShortcut("]")
      }

      ToolbarItem(placement: .principal) {
        if compact {
          Menu(sectionName, systemImage: p.page.symbol) {
            destinations
          }.labelStyle(.titleAndIcon)
        } else {
          Picker("Review section", selection: Binding(get: { p.page }, set: { h.visit($0) })) {
            Text("Discussion").tag(Page.discussion)
            Text("Evidence").tag(Page.document)
            Text("Timeline").tag(Page.task)
            if p.page == .agent { Text("Agent").tag(Page.agent) }
          }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
      }
      ToolbarItemGroup {
        Menu("Switch Project", systemImage: "folder") { projectChoices }
        Button("Search", systemImage: "magnifyingglass") {
          query = ""
          searching = true
        }.keyboardShortcut("k")
      }
    }

    .background {
      Group {
        Button("Discussion") { h.visit(.discussion) }.keyboardShortcut("1")
        Button("Evidence") { h.visit(.document) }.keyboardShortcut("2")
        Button("Timeline") { h.visit(.task) }.keyboardShortcut("3")
        Button("Open Notes") { h.visit(.document) }.keyboardShortcut("e")
      }.hidden()
    }
    .sheet(isPresented: $searching) { search }
    .sheet(isPresented: $authoring) {
      VStack(alignment: .leading, spacing: 16) {
        Text(p.name + "  /  " + r.title).foregroundStyle(.secondary)
        Text("Reply to " + r.author).font(.title2.bold())
        TextEditor(text: draft).font(.body).padding(8).background(
          paper, in: RoundedRectangle(cornerRadius: 9))
        HStack {
          Button("Keep Draft") { authoring = false }.keyboardShortcut(.cancelAction)
          Spacer()
          Button("Review Reply…") { confirm = true }.disabled(empty)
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
      .scrollPosition(
        Binding(get: { positions[key] ?? ScrollPosition() }, set: { positions[key] = $0 })
      )
      .id(key)
  }
  @ViewBuilder private func mark(_ project: Int, size: CGFloat = 28) -> some View {
    if project == 0 {
      OutwardFrameMark(size: size)
    } else {
      Image(systemName: "square.stack.3d.up.fill").font(.system(size: size * 0.7)).foregroundStyle(
        OutBuildTheme.auroraIndigo
      ).frame(width: size, height: size)
    }
  }

  private var projectChoices: some View {
    Picker("Switch Project", selection: Binding(get: { p.project }, set: { h.resume($0) })) {
      ForEach(h.projects, id: \.project) { place in
        Text(place.name).tag(place.project)
      }
    }.pickerStyle(.inline)
  }

  private var projectRail: some View {
    ScrollView(.vertical) {
      VStack(spacing: 10) {
        ForEach(h.projects, id: \.project) { place in
          let selected = place.project == p.project
          let hovered = hoveredProject == place.project
          let tint = place.project == 0 ? signal : OutBuildTheme.auroraIndigo
          let shape = RoundedRectangle(
            cornerRadius: selected || hovered ? 14 : 22, style: .continuous)
          Button {
            h.resume(place.project)
          } label: {
            ZStack(alignment: .leading) {
              mark(place.project, size: 30)
                .frame(width: 44, height: 44)
                .background(
                  selected || hovered
                    ? tint.opacity(0.16) : Color(nsColor: .controlBackgroundColor), in: shape
                )
                .clipShape(shape)
                .overlay(
                  shape.strokeBorder(selected ? tint.opacity(0.45) : Color.primary.opacity(0.07))
                )
                .frame(width: 66)
              Capsule().fill(Color.primary)
                .frame(width: 4, height: selected ? 32 : hovered ? 15 : 0)
            }.contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help(place.name)
          .accessibilityLabel(place.name)
          .accessibilityAddTraits(selected ? .isSelected : [])
          .onHover { inside in
            if inside { hoveredProject = place.project } else if hovered { hoveredProject = nil }
          }
          .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
          .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected)
        }
      }.padding(.vertical, 12)
    }
    .scrollIndicators(.hidden)
    .frame(width: 66)
    .background(Color.primary.opacity(0.045))
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Projects")
  }

  private var library: some View {
    VStack(spacing: 0) {
      Text(p.name).font(.system(size: 17, weight: .semibold))
        .accessibilityAddTraits(.isHeader)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).frame(minHeight: 64)
      Divider().padding(.horizontal, 16)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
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
          Text("Agents").font(.callout.weight(.semibold)).foregroundStyle(.secondary).padding(
            .top, 12)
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
        }.padding(16)
      }.id(p.project)
    }.safeAreaInset(edge: .bottom) {
      HStack {
        Image(systemName: "person.crop.circle")
        Text("You")
        Spacer()
        Text("Sample data").foregroundStyle(.secondary)
      }.font(.callout).padding()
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
      p.name + " · You → " + r.author + "\n" + r.title + "\n\n" + draft.wrappedValue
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
    HStack(alignment: .bottom, spacing: 15) {
      TextField("Reply to " + r.author + "…", text: draft, axis: .vertical).lineLimit(2...5)
        .textFieldStyle(.plain).font(.system(size: 15))
      Button("Review Reply", systemImage: "arrow.up") { confirm = true }
        .keyboardShortcut(.return, modifiers: .command).labelStyle(.iconOnly).buttonStyle(
          .glassProminent
        ).disabled(empty)
    }.padding(16).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18))
      .frame(maxWidth: 660).padding(.horizontal, 32).padding(.vertical, 18)
      .alert("Send sample reply?", isPresented: $confirm) {
        actions
      } message: {
        receipt
      }
  }

  private var report: some View {
    VStack(alignment: .leading, spacing: 23) {
      Label("Review notes   /   Version 3", systemImage: "doc.text").foregroundStyle(accent).font(
        .headline)
      Text(r.report).font(.system(size: 36, weight: .semibold, design: .serif))
      byline(r.author, "Updated at 9:42 AM")
      Divider()
      Text("What changed").font(.title2.bold())
      Text(r.finding).font(.system(size: 18, design: .serif)).lineSpacing(7).textSelection(.enabled)
      Text("Still to check").font(.title2.bold())
      Text(r.next).font(.system(size: 18, design: .serif)).lineSpacing(7).textSelection(.enabled)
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
      }.buttonStyle(.glass)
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
        } else {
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
          if wide && !focus { notes.frame(width: min(300, width * 0.275)).padding(.top, 22) }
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
            Text("Agent in " + p.name).foregroundStyle(.secondary)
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
      event(.agent, "9:10 AM", r.author + " joined", p.name, last: true)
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
      ) { authoring = true }.buttonStyle(.glassProminent).tint(accent)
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
  private var search: some View {
    VStack {
      TextField("Search \(p.name)", text: $query).textFieldStyle(
        .roundedBorder)
      List {
        ForEach(group) { item in
          let name = Place(id: item.id, page: .discussion).name
          ForEach([Page.discussion, .document, .task, .agent], id: \.self) { page in
            let title = page == .agent ? item.author : page == .document ? item.report : item.title
            let line = name + " · " + (page == .task ? "Timeline" : page.rawValue) + " · " + title
            if query.isEmpty || line.localizedCaseInsensitiveContains(query) {
              Button {
                h.visit(page, item.id)
                searching = false
              } label: {
                Label(line, systemImage: page.symbol)
              }.buttonStyle(.plain)
            }
          }
        }
      }
      Button("Close") { searching = false }.keyboardShortcut(.cancelAction)
    }.padding().frame(width: 545, height: 390)
  }
}

private struct EventLink: ViewModifier {
  let active: Bool
  let action: () -> Void
  func body(content: Content) -> some View {
    if active { Button(action: action) { content }.buttonStyle(.plain) } else { content }
  }
}
