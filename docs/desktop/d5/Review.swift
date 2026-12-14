import SwiftUI
import AppKit

private let signal = OutBuildTheme.signal
private let requests = Request.samples
private let capture = ProcessInfo.processInfo.environment["REVIEW_CAPTURE"]

private struct ProviderMark: View {
    let name: String
    var size: CGFloat = 20

    private static let artwork: [String: NSImage] = {
        var images = [String: NSImage]()
        for provider in Set(requests.map { $0.author.lowercased() }) {
            if let url = Bundle.main.url(forResource: provider, withExtension: "svg", subdirectory: "Agents"),
               let image = NSImage(contentsOf: url), image.isValid {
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
struct ReviewApp: App {
    var body: some Scene {
        Window("OutBuild Review", id: "review") {
            Workspace()
                .frame(minWidth: 680, minHeight: 480)
                .task {
                    NSApp.activate(ignoringOtherApps: true)
                    guard let file = capture else { return }
                    try? await Task.sleep(for: .milliseconds(300))
                    guard let window = NSApp.windows.first(where: { $0.canBecomeMain }) else { return }
                    if ProcessInfo.processInfo.environment["LIGHT"] == "1" { NSApp.appearance = NSAppearance(named: .aqua); window.appearance = NSApp.appearance; window.backgroundColor = .white }
                    let width = Double(ProcessInfo.processInfo.environment["WIDTH"] ?? "") ?? 1280
                    window.setFrame(NSRect(x: 60, y: 140, width: width, height: 708), display: true)
                    try? await Task.sleep(for: .seconds(1))
                    if let surface = window.contentView?.superview,
                       let rep = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) {
                        surface.cacheDisplay(in: surface.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                    }
                    NSApp.terminate(nil)
                }
        }.defaultSize(width: 1210, height: 715).windowToolbarStyle(.unified)
    }
}

private struct Workspace: View {
    @State private var session = Session()
    @State private var focus = ProcessInfo.processInfo.environment["READING"] == "1"
    @State private var visibility = NavigationSplitViewVisibility.all
    @State private var confirming: Request?
    @State private var query = ""
    @State private var searching = false
    @State private var section = 0
    @State private var positions: [Int: ScrollPosition] = [:]
    @FocusState private var editing: Bool
    private let sections = ["Inbox", "Work", "Documents", "Agents"]
    private let icons = ["tray", "checklist", "doc.on.doc", "person.2"]
    private var item: Request { requests[session.current] }
    private var pending: [Request] { requests.filter { session.replies[$0.id] == nil } }

    var body: some View {
        Group {
            if capture != nil {
                HStack(spacing: 0) {
                    sidebar.frame(width: 232).background(Color(nsColor: .windowBackgroundColor))
                    Divider()
                    detail.background(Color(nsColor: .windowBackgroundColor))
                }
            } else {
                NavigationSplitView(columnVisibility: $visibility) {
                    sidebar.navigationSplitViewColumnWidth(min: 195, ideal: 232, max: 320)
                } detail: { detail }
                .navigationSplitViewStyle(.balanced)
            }
        }
        .navigationTitle(focus ? "Evidence" : sections[section])
        .toolbar {
            ToolbarItemGroup {
                Button(focus ? "Return to discussion" : "Expand evidence",
                       systemImage: focus ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    section = 0
                    focus.toggle()
                }.keyboardShortcut("e").help(focus ? "Return to discussion (⌘E)" : "Expand evidence (⌘E)")
                Button("Search", systemImage: "magnifyingglass") { query = ""; searching = true }
                    .keyboardShortcut("k").help("Search sample data (⌘K)")
            }
            ToolbarItem {
                Menu("Preview options", systemImage: "ellipsis.circle") {
                    Toggle("Simulate offline", isOn: $session.offline)
                    Button("Reset sample session") {
                        session = Session(); positions = [:]; section = 0; focus = false
                    }
                }
            }
        }
        .sheet(item: $confirming) { request in
            VStack(alignment: .leading, spacing: 16) {
                Text("Request changes").font(.title2.bold())
                Text("OutBuild  /  \(request.title)").foregroundStyle(.secondary)
                HStack { Text("You →"); ProviderMark(name: request.author); Text(request.author) }
                ScrollView { Text(session.drafts[request.id] ?? "").frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 108)
                Text("Preview only. The task stays in review. No message leaves this Mac.").foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Keep editing") { confirming = nil; editing = true }.keyboardShortcut(.cancelAction)
                    Button("Simulate send") {
                        if session.submit(for: request.id) { confirming = nil }
                    }.keyboardShortcut(.defaultAction).disabled(session.offline)
                }
            }.padding(24).frame(width: 490)
        }
        .sheet(isPresented: $searching) {
            VStack(alignment: .leading, spacing: 14) {
                TextField("Search requests, agents and reports", text: $query).textFieldStyle(.roundedBorder)
                let matches = requests.filter {
                    query.isEmpty || [$0.title, $0.author, $0.report].joined(separator: " ").localizedCaseInsensitiveContains(query)
                }
                ForEach(matches) { request in
                    Button { open(request); searching = false } label: {
                        HStack { ProviderMark(name: request.author); Text("\(request.title)  ·  \(request.author)") }
                    }.buttonStyle(.plain)
                }
                if matches.isEmpty { Text("No matching requests").foregroundStyle(.secondary) }
                Button("Close") { searching = false }.keyboardShortcut(.cancelAction)
            }.padding(22).frame(width: 460)
        }
    }

    func open(_ request: Request, reading: Bool = false) {
        editing = false
        section = 0
        session.current = request.id
        focus = reading
    }

    var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    OutwardFrameMark(size: 32)
                    VStack(alignment: .leading) {
                        Text("OutBuild").font(.headline)
                        Text("Sample project").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(10).padding(.bottom, 8)
                ForEach(sections.indices, id: \.self) { i in
                    Button { section = i; focus = false } label: {
                        HStack {
                            Image(systemName: icons[i]).foregroundStyle(signal).frame(width: 20)
                            Text(sections[i])
                            Spacer()
                            if i == 0 { Text("\(pending.count)").foregroundStyle(.secondary) }
                        }.padding(8).background(i == section ? Color.primary.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain).accessibilityAddTraits(i == section ? .isSelected : [])
                }
                group("Needs You", pending)
                if pending.isEmpty { Text("All requests answered").foregroundStyle(.secondary).padding(8) }
                if !session.replies.isEmpty { group("Waiting", requests.filter { session.replies[$0.id] != nil }) }
            }.padding(.horizontal, 12)
        }
        .safeAreaInset(edge: .bottom) {
            Label(session.offline ? "Offline preview" : "Local preview", systemImage: session.offline ? "wifi.slash" : "macwindow")
                .font(.callout).foregroundStyle(.secondary).padding()
        }
    }

    func group(_ title: String, _ rows: [Request]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.bold()).foregroundStyle(.secondary).padding(.leading, 9).padding(.top, 24)
            ForEach(rows) { row in
                let active = section == 0 && item.id == row.id
                Button { open(row) } label: {
                    HStack(spacing: 9) {
                        ProviderMark(name: row.author)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.title).fontWeight(active ? .semibold : .regular)
                            Text(row.author + ((session.drafts[row.id] ?? "").isEmpty ? "" : "  ·  Draft"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(9)
                        .background(active ? signal.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    var detail: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 795
            if section != 0 {
                library
            } else if focus {
                HStack(spacing: 0) {
                    report(expanded: true)
                    if wide {
                        Divider()
                        discussion(summary: true).frame(width: 355)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    discussion(summary: false)
                    if wide {
                        Divider()
                        report(expanded: false).frame(width: min(410, geo.size.width * 0.41))
                    }
                }
            }
        }
    }

    var library: some View {
        List {
            ForEach(requests) { row in
                Button { open(row, reading: section == 2) } label: {
                    HStack(spacing: 12) {
                        ProviderMark(name: row.author, size: 24)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(section == 2 ? row.report : section == 3 ? row.author : row.title).font(.headline)
                            Text(section == 1 ? "In review  ·  \(row.author)" : row.title).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    func discussion(summary: Bool) -> some View {
        let id = item.id
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 7) {
                        Label(session.waiting ? "Waiting for \(item.author)" : "Review requested",
                              systemImage: session.waiting ? "clock" : "arrow.turn.down.right")
                            .font(.callout.weight(.medium)).foregroundStyle(signal)
                        Text(item.title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                        Text("Owner  \(item.author)    ·    Reviewer  You").foregroundStyle(.secondary)
                    }
                    Divider()
                    if !summary {
                        entry("You", "09:18", item.context)
                        entry(item.author, "10:24", item.update)
                        Button { focus = true } label: {
                            Label(item.report, systemImage: "doc.text").foregroundStyle(signal)
                        }.buttonStyle(.plain).padding(.leading, 44).help("Expand evidence")
                    }
                    entry(item.author, "10:42", item.question)
                    ForEach(Array((session.replies[id] ?? []).enumerated()), id: \.offset) { index, text in
                        entry("You", "Simulated", text).id(index)
                    }
                }.frame(maxWidth: 660, alignment: .leading).padding(summary ? 22 : 32).frame(maxWidth: .infinity)
            }
            .scrollPosition(Binding(get: { summary ? ScrollPosition(edge: .top) : (positions[id] ?? ScrollPosition(edge: .top)) },
                                    set: { if !summary { positions[id] = $0 } }))
            .onChange(of: session.replies[id]?.count ?? 0) { old, count in
                if count > old { reader.scrollTo(count - 1, anchor: .bottom) }
            }
            .safeAreaInset(edge: .bottom) { composer(id) }
        }.id(id)
    }

    func entry(_ author: String, _ time: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ProviderMark(name: author, size: 25)
                .frame(width: 32, height: 32)
                .background(author == "You" ? signal.opacity(0.12) : .clear, in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text(author).bold(); Text(time).font(.caption).foregroundStyle(.secondary) }
                Text(text).font(.system(size: 15)).lineSpacing(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }

    func composer(_ id: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if session.offline { Text("Offline · Your draft stays here until you reconnect.").foregroundStyle(.secondary) }
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Ask \(item.author) for changes…", text: Binding(get: { session.drafts[id] ?? "" }, set: { session.drafts[id] = $0 }), axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...4).focused($editing).font(.body)
                    .padding(12).background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 15))
                Button("Review request", systemImage: "arrow.up") { confirming = item }
                    .labelStyle(.iconOnly).buttonStyle(.glassProminent).tint(signal).controlSize(.large)
                    .help("Review request before sending (⌘Return)").keyboardShortcut(.return, modifiers: .command)
                    .disabled(session.offline || (session.drafts[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(20)
    }

    func report(expanded: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Button { focus.toggle() } label: {
                    Label(expanded ? "Back to discussion" : "Expand evidence",
                          systemImage: expanded ? "chevron.left" : "arrow.up.left.and.arrow.down.right")
                }.buttonStyle(.plain).foregroundStyle(signal)
                Divider()
                Label("Review notes  ·  Version 3", systemImage: "doc.text").foregroundStyle(.secondary)
                Text(item.report).font(.system(size: expanded ? 32 : 23, weight: .semibold, design: .serif)).accessibilityAddTraits(.isHeader)
                Text(item.finding).font(.system(size: expanded ? 18 : 16, design: .serif)).lineSpacing(6)
                Divider()
                Label("What to check", systemImage: "scope").font(.headline)
                Text(item.next).font(.system(size: expanded ? 18 : 16, design: .serif)).lineSpacing(6)
                if expanded {
                    HStack { ProviderMark(name: item.author); Text("Requested by \(item.author)").foregroundStyle(.secondary) }
                    Text(item.question).font(.body).lineSpacing(4)
                }
            }.textSelection(.enabled).frame(maxWidth: 650, alignment: .leading).padding(32).frame(maxWidth: .infinity)
        }.background(Color(nsColor: .textBackgroundColor)).id(item.id)
    }
}
