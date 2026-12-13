import SwiftUI
import AppKit

private let snapshot = ProcessInfo.processInfo.environment["STUDY_CAPTURE"] != nil
private let signal = OutBuildTheme.signal
private let names = ["Inbox", "Work", "Documents", "Agents"]
private let symbols = ["tray", "checklist", "doc.on.doc", "person.2"]
private let modes = ["Inbox", "Discussion", "Evidence"]
private let titles = ["Team join recovery", "Review the handoff guide", "Access to project settings", "Check the offline draft"]
private let owners = ["Claude", "Codex", "Antigravity", "Claude"]
private let times = ["10:42", "10:15", "09:30", "Yesterday"]
private let questions = [
    "Can you confirm that agents keep Team access if saving their local profile fails?",
    "Does the new guide explain how to return a task to its owner?",
    "Can you review the new permission wording before I update Settings?",
    "Can you check that the local draft survives a reconnect?"
]

@main
struct Study: App {
    var body: some Scene {
        Window("OutBuild", id: "study") {
            Review()
                .frame(minWidth: 700, minHeight: 500)
                .task {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    try? await Task.sleep(for: .milliseconds(180))
                    if let file = ProcessInfo.processInfo.environment["STUDY_CAPTURE"],
                       let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                        let width = Double(ProcessInfo.processInfo.environment["WIDTH"] ?? "") ?? 1200
                        window.setFrame(NSRect(x: 735-width/2, y: 130, width: width, height: 726), display: true)
                        try? await Task.sleep(for: .seconds(1))
                        if let surface = window.contentView?.superview,
                           let rep = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) {
                            surface.cacheDisplay(in: surface.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                        }
                        NSApp.terminate(nil)
                    }
                }
        }
        .defaultSize(width: 1200, height: 700)
        .windowToolbarStyle(.unified)
    }
}

private struct Review: View {
    @State private var mode = Int(ProcessInfo.processInfo.environment["MODE"] ?? "") ?? 1
    @State private var selected = 0
    @State private var composing = false
    @State private var draft = ""
    @State private var sent = [Int:String]()
    @State private var showProof = false
    @State private var queueOpen = false
    @State private var area = 0
    @State private var search = false
    @State private var query = ""
    @State private var visibility = NavigationSplitViewVisibility.all

    var body: some View {
        Group {
            if mode == 2 {
                content
            } else if snapshot {
                HStack(spacing: 0) { sidebar.frame(width: 196); Divider(); content }
            } else {
                NavigationSplitView(columnVisibility: $visibility) {
                    sidebar.navigationSplitViewColumnWidth(min: 165, ideal: 196, max: 248)
                } detail: { content }
                .navigationSplitViewStyle(.balanced)
            }
        }
        .navigationTitle(mode == 2 ? "OutBuild" : names[area])
        .toolbar {
            ToolbarItem(placement: .principal) {
                if mode == 2 && snapshot {
                    HStack(spacing: 22) {
                        ForEach(names.indices, id: \.self) { i in
                            Text(names[i]).foregroundStyle(area == i ? signal : Color.primary)
                        }
                    }
                } else if mode == 2 {
                    Picker("Section", selection: $area) {
                        ForEach(names.indices, id: \.self) { i in Text(names[i]).tag(i) }
                    }.pickerStyle(.segmented).labelsHidden()
                }
            }
            ToolbarItemGroup {
                Button("Requests", systemImage: "tray.full") { queueOpen.toggle() }
                    .popover(isPresented: $queueOpen) { queue.frame(width: 320, height: 430) }
                Button("Search", systemImage: "magnifyingglass") { query = ""; search = true }
                    .keyboardShortcut("k")
                    .popover(isPresented: $search) {
                        VStack {
                            TextField("Find a sample request", text: $query)
                            ForEach(titles.indices.filter { query.isEmpty || titles[$0].localizedCaseInsensitiveContains(query) }, id: \.self) { i in
                                Button(titles[i]) { choose(i); search = false }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding().frame(width: 310)
                    }
            }
            ToolbarItem {
                Menu {
                    ForEach(modes.indices, id: \.self) { i in
                        Button(modes[i]) { area = 0; mode = i }.keyboardShortcut(KeyEquivalent(Character(String(i+1))))
                    }
                } label: { Label("Designs", systemImage: "rectangle.3.group") }
                .help("Compare layouts (⌘1, ⌘2, ⌘3)")
            }
        }
        .sheet(isPresented: $composing) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Ask for changes").font(.title2.bold())
                Text("OutBuild  /  You → \(owners[selected])  /  \(titles[selected])")
                TextEditor(text: $draft).font(.body).frame(height: 120).border(.separator)
                HStack {
                    Text("Preview only · Nothing will be sent").foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { composing = false }.keyboardShortcut(.cancelAction)
                    Button("Simulate request") { sent[selected] = draft; composing = false }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width: 530)
        }
    }

    var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
            HStack { OutwardFrameMark(size: 30); Text("OutBuild").font(.headline) }.padding(.vertical, 16).padding(.leading, 6)
            ForEach(names.indices, id: \.self) { i in
                Button { area = i } label: {
                    HStack {
                        Image(systemName: symbols[i]).frame(width: 20).foregroundStyle(signal)
                        Text(names[i])
                        Spacer()
                        if i == 0 { Text("4").foregroundStyle(.secondary) }
                    }.padding(8).background(area == i ? Color.primary.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).accessibilityAddTraits(area == i ? .isSelected : [])
            }
            Text("Recent").font(.subheadline.bold()).foregroundStyle(.secondary).padding(.top, 24).padding(.leading, 8)
            VStack(alignment: .leading, spacing: 15) {
                Button { choose(0) } label: { Label("Team join recovery", systemImage: "clock") }
                Button { choose(0); mode = 2 } label: { Label("Test report", systemImage: "doc.text") }
            }.buttonStyle(.plain).padding(8)
            }.padding(.horizontal, 12)
        }.background(snapshot ? Color(nsColor: .windowBackgroundColor) : .clear)
        .safeAreaInset(edge: .bottom) {
            Label("Design preview", systemImage: "square.dashed").foregroundStyle(.secondary).padding()
        }
    }

    func choose(_ i: Int) {
        selected = i; area = 0; queueOpen = false; showProof = false
    }

    var queue: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("Needs You").font(.title2.bold()).padding(10)
                ForEach(titles.indices, id: \.self) { i in
                    Button { choose(i) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(owners[i]).fontWeight(.medium)
                                Spacer()
                                Text(times[i]).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(titles[i]).font(.headline)
                            Text(questions[i]).foregroundStyle(.secondary).lineLimit(2)
                        }.padding(12).contentShape(Rectangle())
                            .background(i == selected ? signal.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain)
                }
            }.padding(10)
        }
    }

    var content: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 800
            HStack(spacing: 0) {
                if area != 0 {
                    library
                } else if selected != 0 {
                    queue.frame(width: 265)
                    Divider()
                    reading { heading; request; actions }
                } else if mode == 0 {
                    if wide { queue.frame(width: 292); Divider() }
                    reading {
                        heading; request
                        if !wide { proofButton }; if wide || showProof { report }
                        actions
                    }
                } else if mode == 1 {
                    reading {
                        heading
                        entry("Codex", "09:18", "The server accepted the join, but the profile couldn’t be saved. Can we recover without a second grant?")
                        entry("Claude", "10:24", "I kept the enrolled identity and tested recovery with the original key. Both checks passed.")
                        if !wide { proofButton; if showProof { report } }
                        request
                        if let response = sent[selected] { entry("You", "Simulated", response) }
                    }
                    .safeAreaInset(edge: .bottom) {
                        Button { draft = ""; composing = true } label: {
                            HStack {
                                Image(systemName: "arrowshape.turn.up.left")
                                Text("Ask Claude for changes…")
                                Spacer()
                                Image(systemName: "square.and.pencil")
                            }.padding(14).contentShape(Rectangle())
                        }.buttonStyle(.plain).background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
                        .padding(24)
                    }
                    if wide { Divider(); reading { report }.frame(width: min(415, geo.size.width * 0.41)).background(.quaternary.opacity(0.38)) }
                } else {
                    reading { report; if !wide { heading; request; actions } }
                    if wide { Divider(); reading { heading; request; actions }.frame(width: 360).background(.quaternary.opacity(0.38)) }
                }
            }
        }
    }

    var library: some View {
        List {
            Section(names[area]) {
                ForEach(Array((area == 1 ? titles : area == 2 ? ["Test report"] : ["Claude","Codex","Antigravity"]).enumerated()), id: \.offset) { index, title in
                    Button(title) {
                        if area == 2 { mode = 2 }
                        choose(area == 1 ? index : area == 3 && index == 2 ? 2 : 0)
                    }
                }
            }
        }
    }

    func reading<Body: View>(@ViewBuilder _ body: () -> Body) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22, content: body)
                .frame(maxWidth: 650, alignment: .leading).padding(30).frame(maxWidth: .infinity)
        }.id(selected)
    }

    var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Review requested", systemImage: "arrow.turn.down.right").foregroundStyle(signal).fontWeight(.medium)
            Text(titles[selected]).font(.system(size: 25, weight: .bold))
            Text("Owned by \(owners[selected])   ·   Reviewer  You").foregroundStyle(.secondary)
        }
    }

    func entry(_ author: String, _ time: String, _ message: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(String(author.prefix(1))).font(.headline).foregroundStyle(author == "Claude" ? Color.orange : .indigo)
                .frame(width: 32, height: 32).background((author == "Claude" ? Color.orange : .indigo).opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 7) {
                HStack { Text(author).bold(); Text(time).font(.caption).foregroundStyle(.secondary) }
                Text(message).font(.system(size: 14)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    var request: some View { entry(owners[selected], times[selected], questions[selected]) }
    var proofButton: some View {
        Button(showProof ? "Hide test report" : "Show test report") { showProof.toggle() }
    }
    var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider()
            if let response = sent[selected] { entry("You", "Simulated", response) }
            Button { draft = ""; composing = true } label: {
                Label("Ask for changes", systemImage: "arrowshape.turn.up.left")
            }.modifier(ActionStyle())
            if mode == 2 { Text("Design preview · Sample data").font(.caption).foregroundStyle(.secondary) }
        }
    }

    var report: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Test report   /   Version 3", systemImage: "doc.text").foregroundStyle(.secondary)
            Text("Recovering Team access").font(.system(size: mode == 2 ? 30 : 21, weight: .semibold, design: .serif))
            Text("Enrollment succeeded before the local profile could be written. Retrying with the same identity restored access without a new grant.")
                .font(.system(size: mode == 2 ? 17 : 14, design: .serif)).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            Divider()
            ForEach(["Enrollment retained", "Profile restored"], id: \.self) { title in
                HStack(alignment: .top) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(OutBuildTheme.verified)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.headline)
                        Text(title == "Profile restored" ? "The original key reopened the project." : "The server recognized the existing agent.").foregroundStyle(.secondary)
                    }
                }
            }
            if selected == 0 {
                Divider()
                Text("What still needs review").font(.system(size: mode == 2 ? 21 : 17, weight: .semibold, design: .serif))
                Text("Check the recovery instructions on a Mac where the profile folder remains read-only. The agent should know which folder to repair before retrying.").font(.system(size: mode == 2 ? 17 : 14, design: .serif)).lineSpacing(5)
            }
        }.textSelection(.enabled)
    }
}

private struct ActionStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if snapshot {
            content.buttonStyle(.plain).padding(9).background(signal.opacity(0.2), in: Capsule())
        } else {
            content.buttonStyle(.glassProminent).tint(signal).controlSize(.large)
        }
    }
}
