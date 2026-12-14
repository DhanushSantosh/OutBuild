import AppKit
import SwiftUI

private let signal = OutBuildTheme.signal
private let requests = Request.samples
private let capture = ProcessInfo.processInfo.environment["REVIEW_CAPTURE"]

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
struct SpacesApp: App {
  var body: some Scene {
    Window("OutBuild Spaces", id: "review") {
      Workspace()
        .frame(minWidth: 820, minHeight: 540)
        .task {
          NSApp.activate(ignoringOtherApps: true)
          guard let file = capture else { return }
          try? await Task.sleep(for: .milliseconds(300))
          guard let window = NSApp.windows.first(where: { $0.canBecomeMain }) else { return }
          if ProcessInfo.processInfo.environment["LIGHT"] == "1" {
            NSApp.appearance = NSAppearance(named: .aqua)
            window.appearance = NSApp.appearance
            window.backgroundColor = .white
          }
          let width = Double(ProcessInfo.processInfo.environment["WIDTH"] ?? "") ?? 1280
          window.setFrame(
            NSRect(x: 60, y: 140, width: width, height: width < 950 ? 570 : 760), display: true)
          if let idFile = ProcessInfo.processInfo.environment["SPACES_WINDOW"] {
            try? String(window.windowNumber).write(
              toFile: idFile, atomically: true, encoding: .utf8)
            try? await Task.sleep(for: .seconds(3))
          }
          try? await Task.sleep(for: .seconds(1))
          if let surface = window.contentView?.superview,
            let rep = surface.bitmapImageRepForCachingDisplay(in: surface.bounds)
          {
            surface.cacheDisplay(in: surface.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(
              to: URL(fileURLWithPath: file))
          }
          NSApp.terminate(nil)
        }
    }.defaultSize(width: 1210, height: 760).windowToolbarStyle(.unified)
  }
}

private enum Study: Int, CaseIterable {
  case library, notebook, timeline
  var title: String { ["Library", "Notebook", "Timeline"][rawValue] }
}

private struct Workspace: View {
  @State private var study =
    Study(rawValue: Int(ProcessInfo.processInfo.environment["STUDY"] ?? "") ?? 0) ?? .library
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
    Group {
      switch study {
      case .library:
        NavigationSplitView {
          library.navigationSplitViewColumnWidth(min: 218, ideal: 246, max: 310)
        } detail: {
          canvas
        }
        .navigationSplitViewStyle(.balanced)
      case .notebook, .timeline:
        canvas
      }
    }
    .navigationTitle(p.page == .inbox ? "All Projects" : p.name)
    .navigationSubtitle("OutBuild Spaces · Sample")
    .toolbar {
      ToolbarItemGroup(placement: .navigation) {
        Button("Back", systemImage: "chevron.backward") { h.back() }.disabled(h.past.isEmpty)
          .keyboardShortcut("[")
        Button("Forward", systemImage: "chevron.forward") { h.forward() }.disabled(h.future.isEmpty)
          .keyboardShortcut("]")
      }
      ToolbarItem(placement: .principal) {
        Picker("Design", selection: $study) {
          ForEach(Study.allCases, id: \.self) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
      }
      ToolbarItemGroup {
        Menu("Projects", systemImage: "folder") {
          Button("All Projects") { h.visit(.inbox) }
          Button("OutBuild") { h.resume(0) }
          Button("Little Systems") { h.resume(1) }
        }
        Button("Search", systemImage: "magnifyingglass") {
          query = ""
          searching = true
        }.keyboardShortcut("k")
      }
    }
    .background {
      Group {
        Button("Library") { study = .library }.keyboardShortcut("1")
        Button("Notebook") { study = .notebook }.keyboardShortcut("2")
        Button("Timeline") { study = .timeline }.keyboardShortcut("3")
        Button("Evidence") { h.visit(.document) }.keyboardShortcut("e")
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

  private var canvas: some View {
    GeometryReader { geo in
      Group {
        if p.page == .inbox {
          inbox
        } else {
          switch study {
          case .library: detail(p.page)
          case .notebook: notebook(geo.size.width)
          case .timeline: timeline(geo.size.width)
          }
        }
      }.frame(width: geo.size.width, height: geo.size.height)
    }.background(paper)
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

  private var library: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Button {
          h.visit(.inbox)
        } label: {
          Label("All Projects", systemImage: "tray").font(.headline)
        }.buttonStyle(.plain).padding(.vertical, 6)
        ForEach(0..<2, id: \.self) { n in
          VStack(alignment: .leading, spacing: 7) {
            Button {
              h.resume(n)
            } label: {
              HStack {
                mark(n)
                Text(n == 0 ? "OutBuild" : "Little Systems").font(
                  .system(size: 15, weight: .semibold))
                Spacer()
                Image(
                  systemName: n == p.project && p.page != .inbox ? "chevron.down" : "chevron.right"
                ).font(.caption)
              }.contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.vertical, 5)
            if n == p.project && p.page != .inbox {
              ForEach(group) { item in
                Button {
                  h.visit(.discussion, item.id)
                } label: {
                  HStack(spacing: 10) {
                    ProviderMark(name: item.author, size: 19)
                    VStack(alignment: .leading, spacing: 3) {
                      Text(item.title).font(.body.weight(.medium))
                      Text(item.author).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                  }.padding(9).background(
                    p.id == item.id ? accent.opacity(0.14) : .clear,
                    in: RoundedRectangle(cornerRadius: 10)
                  ).contentShape(Rectangle())
                }.buttonStyle(.plain)
              }
              Divider().padding(.vertical, 6)
              Text("Linked to " + r.title).font(.caption.weight(.medium)).foregroundStyle(
                .secondary)
              ForEach([Page.task, .document, .agent], id: \.self) { page in
                Button {
                  h.visit(page)
                } label: {
                  Label(page == .agent ? r.author : page.rawValue, systemImage: page.symbol)
                    .foregroundStyle(page == p.page ? accent : .primary).padding(.leading, 10)
                    .padding(.vertical, 6)
                }.buttonStyle(.plain)
              }
            }
          }
        }
      }.padding(16)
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

  private var path: some View {
    HStack(spacing: 8) {
      mark(p.project, size: 20)
      Menu(p.name) {
        Button("OutBuild") { h.resume(0) }
        Button("Little Systems") { h.resume(1) }
        Button("All Projects") { h.visit(.inbox) }
      }.fixedSize().menuStyle(.borderlessButton)
      Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
      Menu(r.title) {
        ForEach(group) { item in Button(item.title) { h.visit(.discussion, item.id) } }
      }.menuStyle(.borderlessButton).lineLimit(1).help(r.title)
    }.font(.headline)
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
        link(.task, "Review requested by " + r.author)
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
      Text(r.question).font(.system(size: 16)).lineSpacing(4)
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
  @ViewBuilder private func detail(_ page: Page) -> some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          switch page {
          case .discussion: conversation
          case .document: report
          case .agent:
            ProviderMark(name: r.author, size: 64)
            Text(r.author).font(.largeTitle.bold())
            Text("Agent in " + p.name).foregroundStyle(.secondary)
            Divider()
            Text("Requested your review").font(.headline)
            link(.task, r.title)
            link(.document, r.report)
          case .task:
            Label("In review", systemImage: "circle.dotted").foregroundStyle(accent)
            Text(r.title).font(.largeTitle.bold())
            Button {
              h.visit(.agent)
            } label: {
              byline(r.author, "Owner   ·   You review")
            }.buttonStyle(.plain)
            Divider()
            Text("Review question").font(.headline)
            Text(r.question).font(.title2)
            link(.document, r.report)
            Text("Next step").font(.headline)
            Text(r.next).font(.system(size: 16)).lineSpacing(5)
          case .inbox: EmptyView()
          }
          if page != .discussion { link(.discussion, "Open Discussion") }
        }.frame(maxWidth: 660, alignment: .leading).padding(40).frame(maxWidth: .infinity)
      }.id(p)
      if page == .discussion { composer }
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
      link(.task, "Review Task")
      link(.agent, r.author + "’s Profile")
    }
  }
  private func notebook(_ width: CGFloat) -> some View {
    VStack(spacing: 0) {
      HStack {
        path
        Spacer()
        if width < 970 && p.page == .discussion {
          Button("Discussion", systemImage: "bubble.left.and.bubble.right") { margin = true }
            .popover(isPresented: $margin) {
              ScrollView { notes.padding(22) }.frame(width: 340, height: 360)
            }
        }
        Button(
          p.page == .document ? "Show Discussion" : "Focus on Notes",
          systemImage: p.page == .document ? "sidebar.right" : "arrow.up.left.and.arrow.down.right"
        ) { h.visit(p.page == .document ? .discussion : .document) }.buttonStyle(.glass)
      }.padding(.horizontal, 34).padding(.vertical, 16)
      if p.page == .task || p.page == .agent {
        detail(p.page)
      } else {
        ScrollView {
          let side = width >= 970
          HStack(alignment: .top, spacing: 36) {
            VStack(alignment: .leading, spacing: 32) {
              report
              if !side && p.page == .discussion {
                Divider()
                notes
              }
            }.padding(38).frame(maxWidth: 720, alignment: .leading)
              .background(paper, in: RoundedRectangle(cornerRadius: 13))
              .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
            if side && p.page == .discussion {
              notes.frame(width: min(310, width * 0.27)).padding(.top, 28)
            }
          }.frame(maxWidth: .infinity).padding(.horizontal, 32).padding(.vertical, 16)
        }.id(p)
      }
    }.background(Color(nsColor: .windowBackgroundColor))
  }
  private func timeline(_ width: CGFloat) -> some View {
    HStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 26) {
          path
          Text("Today").font(.system(size: 34, weight: .bold))
          ForEach([Page.discussion, .document, .task, .agent], id: \.self) { page in
            let active = p.page == page
            Button {
              h.visit(page)
            } label: {
              HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 9) {
                  Image(systemName: page.symbol).font(.title3).foregroundStyle(
                    active ? accent : .secondary
                  ).frame(width: 28)
                  if page != .agent { Rectangle().fill(.quaternary).frame(width: 1, height: 53) }
                }
                VStack(alignment: .leading, spacing: 7) {
                  Text(eventTime(page)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                  Text(event(page)).font(.system(size: 16, weight: .semibold)).foregroundStyle(
                    active ? accent : .primary)
                  Text(page == .document ? r.report : page == .agent ? r.author : r.title)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if active { Image(systemName: "chevron.right").foregroundStyle(accent) }
              }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
          }
          Divider()
          Text("Other Work").font(.headline)
          ForEach(group.filter { $0.id != r.id }) { item in
            Button {
              h.visit(.discussion, item.id)
            } label: {
              HStack {
                ProviderMark(name: item.author)
                Text(item.title)
                Spacer()
                Image(systemName: "arrow.right")
              }
            }.buttonStyle(.plain)
          }
        }.padding(28)
      }.frame(width: min(410, max(335, width * 0.34)))
      detail(p.page).background(paper, in: RoundedRectangle(cornerRadius: 20)).clipShape(
        RoundedRectangle(cornerRadius: 20)
      ).padding([.trailing, .vertical], 14)
    }.background(accent.opacity(0.055)).background(Color(nsColor: .windowBackgroundColor))
  }
  private func eventTime(_ page: Page) -> String {
    switch page {
    case .discussion: "9:45 AM"
    case .document: "9:42 AM"
    case .task: "9:20 AM"
    default: "9:10 AM"
    }
  }
  private func event(_ page: Page) -> String {
    switch page {
    case .discussion: "Review requested"
    case .document: "Notes revised"
    case .task: "Task started"
    default: "Agent joined"
    }
  }
  private var inbox: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text("All Projects").font(.largeTitle.bold())
        ForEach(0..<2, id: \.self) { n in
          HStack {
            mark(n)
            Text(n == 0 ? "OutBuild" : "Little Systems").font(.title2.bold())
            Spacer()
            Button("Resume") { h.resume(n) }
          }
          ForEach(requests.filter { $0.id / 2 == n }) { item in
            Button {
              h.visit(.discussion, item.id)
            } label: {
              HStack(spacing: 16) {
                ProviderMark(name: item.author, size: 26)
                VStack(alignment: .leading, spacing: 5) {
                  Text(item.title).font(.headline)
                  Text(item.question).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
              }.contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
          Divider()
        }
      }.frame(maxWidth: 670).padding(38).frame(maxWidth: .infinity)
    }
  }
  private var search: some View {
    VStack {
      TextField("Search projects, discussions, notes and agents", text: $query).textFieldStyle(
        .roundedBorder)
      List {
        ForEach(requests) { item in
          let name = Place(id: item.id, page: .discussion).name
          ForEach([Page.discussion, .document, .task, .agent], id: \.self) { page in
            let title = page == .agent ? item.author : page == .document ? item.report : item.title
            let line = name + " · " + page.rawValue + " · " + title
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
