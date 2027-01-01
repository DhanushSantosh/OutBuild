import SwiftUI

/// OutBuild Agent's own place in the window, beside the projects rather than
/// inside one (RFC 0056): the chat on screen, with the composer floating over it.
struct AgentView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var center: AgentCenter
    @State private var webPage: URL?

    var body: some View {
        AgentConversation(center: center, chat: center.current)
            .id(center.current.id)
            .outbuildNoticeArea(\.page)
            .safeAreaInset(edge: .top, spacing: 0) {
                titleBar.background(OutBuildTheme.windowCanvas.ignoresSafeArea(.container, edges: .top))
            }
            .background(OutBuildTheme.windowCanvas.ignoresSafeArea(.container, edges: .top))
            .environment(\.openURL, OpenURLAction { url in
                if let link = AgentLink(url) {
                    Task { await workspace.open(link) }
                } else if ["https", "http"].contains(url.scheme) {
                    webPage = url
                }
                return .handled
            })
            .task {
                if !workspace.projectsLoaded { await workspace.refreshKnownProjects() }
                await center.connect()
            }
            // A reply could carry project details away inside an address, so show all of it first.
            .confirmationDialog("Open this page in your browser?", isPresented: $webPage.isPresent(), presenting: webPage) { page in
                Button("Open Page") { NSWorkspace.shared.open(page) }
            } message: { page in
                Text("The agent wrote this address. Open it only if you recognize it.\n\n\(page.absoluteString)")
            }
    }

    private var titleBar: some View {
        HStack(spacing: 12) {
            if !workspace.showProjectSidebar {
                HStack(spacing: 2) {
                    barButton("Show Chats", "sidebar.left", help: "Show chats (⌘\\)") { workspace.showProjectSidebar = true }
                    barButton("New Chat", "square.and.pencil", help: "New chat (⌘N)") { center.newChat() }
                }
                .padding(.horizontal, 6).padding(.vertical, 3)
                .outbuildFloatingGlassCapsule()
            }
            if center.selection != nil {
                Text(center.current.title).font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, OutBuildMetrics.gutter)
        .frame(height: OutBuildMetrics.header)
    }

    private func barButton(_ title: String, _ symbol: String, help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 13.5, weight: .medium))
                .frame(width: 30, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(title)
    }
}

private extension Binding {
    /// Whether there is a value, for the alerts and dialogs about it.
    func isPresent<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}

// MARK: - Chats

/// Saved chats, newest first, in the place a project's pages have.
struct AgentSidebar: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var center: AgentCenter
    @State private var renaming: AgentChat?
    @State private var newTitle = ""
    @State private var deleting: AgentChat?
    @State private var hovered: UUID?
    @State private var choosing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("OutBuild Agent").font(.system(size: 17, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { workspace.showProjectSidebar = false } label: {
                    Image(systemName: "sidebar.left").font(.system(size: 14)).foregroundStyle(.secondary)
                        .frame(width: 28, height: 28, alignment: .trailing).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Hide chats (⌘\\)").accessibilityLabel("Hide Chats")
            }
            .padding(.horizontal, OutBuildMetrics.columnGutter)
            .frame(height: OutBuildMetrics.header)

            Button { center.newChat() } label: {
                rowLabel("New Chat", "square.and.pencil", selected: center.selection == nil)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(center.selection == nil ? .isSelected : [])
            .help("New chat (⌘N)")
            .padding(.horizontal, OutBuildMetrics.rowInset).padding(.top, 16).padding(.bottom, 6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(AgentChat.grouped(center.chats), id: \.title) { group in
                        Text(group.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, OutBuildMetrics.rowInset).padding(.top, 14).padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.chats, content: row)
                    }
                }
                .padding(.horizontal, OutBuildMetrics.rowInset).padding(.bottom, 16)
            }
            .outbuildScrollEdge(canvas: nil)

            Hairline().padding(.horizontal, OutBuildMetrics.columnGutter)
            footer
        }
        .task { center.loadChats() }
        .alert("Rename Chat", isPresented: $renaming.isPresent(), presenting: renaming) { chat in
            TextField("Name", text: $newTitle)
            Button("Rename") { center.rename(chat.id, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(deleting?.title ?? "")”?", isPresented: $deleting.isPresent(), presenting: deleting) { chat in
            Button("Delete Chat", role: .destructive) { center.delete(chat.id) }
        } message: { _ in
            Text("This removes the chat from this Mac, including the copy Codex keeps. You can't undo this.")
        }
    }

    private func rowLabel(_ title: String, _ symbol: String, selected: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 12.5)).frame(width: 18)
                .foregroundStyle(selected ? OutBuildTheme.signal : .secondary)
            Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? OutBuildTheme.signal : .primary)
            Spacer(minLength: 0)
        }
        .modifier(SidebarRow(selected: selected, hovered: false))
    }

    private func row(_ chat: AgentChat) -> some View {
        let selected = center.selection == chat.id
        return Button { center.select(chat.id) } label: {
            HStack(spacing: 8) {
                Text(chat.title).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 0)
                if center.needsAnswer(chat) {
                    Image(systemName: "questionmark.circle.fill").foregroundStyle(OutBuildTheme.caution)
                        .accessibilityLabel("Waiting for your answer")
                } else if center.isWorking(chat) {
                    ProgressView().controlSize(.mini).accessibilityLabel("Writing a reply")
                } else if center.unseen.contains(chat.id) {
                    Circle().fill(OutBuildTheme.signal).frame(width: 7, height: 7).accessibilityLabel("New reply")
                }
            }
            .modifier(SidebarRow(selected: selected, hovered: hovered == chat.id))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? chat.id : hovered == chat.id ? nil : hovered }
        .help("\(chat.title)\n\(center.scopeName(chat.scope)) · \(chat.updated.formatted(date: .abbreviated, time: .shortened))")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button("Rename…", systemImage: "pencil") {
                newTitle = chat.title
                renaming = chat
            }
            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = chat }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { choosing = true } label: {
                footerLabel("Projects it works in", "folder",
                            detail: "\(center.readable(scope: nil).count) of \(workspace.knownProjects.filter(\.canBeRead).count)")
            }
            .buttonStyle(.plain)
            .popover(isPresented: $choosing, arrowEdge: .trailing) { AgentProjectsChooser(workspace: workspace, center: center) }
            if center.phase == .ready {
                Menu {
                    if let resets = center.usage?.resets {
                        Text("Plan limit resets \(resets.formatted(date: .abbreviated, time: .shortened))")
                    }
                    Button("Sign Out of ChatGPT") { Task { await center.signOut() } }
                } label: {
                    footerLabel("ChatGPT", "person.crop.circle", detail: center.usage.map { "\($0.percent)% used" } ?? "",
                                urgent: (center.usage?.percent ?? 0) >= 90)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            }
        }
        .padding(.horizontal, OutBuildMetrics.rowInset).padding(.vertical, 10)
    }

    private func footerLabel(_ title: String, _ symbol: String, detail: String, urgent: Bool = false) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 12.5)).foregroundStyle(.secondary).frame(width: 18)
            Text(title).font(.system(size: 12.5))
            Spacer(minLength: 4)
            Text(detail).font(.system(size: 11).monospacedDigit()).foregroundStyle(urgent ? OutBuildTheme.caution : .secondary)
        }
        .lineLimit(1)
        .modifier(SidebarRow(selected: false, hovered: false))
    }
}

private struct SidebarRow: ViewModifier {
    let selected: Bool
    let hovered: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, OutBuildMetrics.rowInset)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(selected ? OutBuildTheme.selectionFill : hovered ? OutBuildTheme.subtleFill : .clear,
                        in: RoundedRectangle(cornerRadius: OutBuildMetrics.rowRadius, style: .continuous))
            .contentShape(Rectangle())
    }
}

private extension DiscoveredProject {
    var canBeRead: Bool { existsOnDisk && hasOutBuildConfig && projectID != nil }
}

/// Every project's switch in one place. Each project's settings have its own too.
private struct AgentProjectsChooser: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var center: AgentCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Projects it works in").font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(workspace.knownProjects.filter(\.canBeRead)) { item in
                        HStack(spacing: 10) {
                            ProjectTile(item, hovered: true, size: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).lineLimit(1)
                                if item.isTeam { Text("Team project").font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Toggle("Let OutBuild Agent work in \(item.name)", isOn: Binding(
                                get: { center.allows(item) }, set: { center.setAllowed($0, item) }
                            ))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        }
                    }
                }
            }
            .frame(maxHeight: 280)
            .fixedSize(horizontal: false, vertical: true)
            Text("It asks you before every change. What it reads to answer you is sent to OpenAI. Team projects include your teammates' work, so they start off.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(OutBuildMetrics.columnGutter)
        .frame(width: 320)
    }
}

/// The agent's place in the rail, above the projects.
struct AgentRailButton: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var center: AgentCenter
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let selected = workspace.showsAgent
        let shape = RoundedRectangle(cornerRadius: selected || hovered ? 14 : 22, style: .continuous)
        Button { workspace.openAgent() } label: {
            ZStack(alignment: .leading) {
                Image(systemName: AgentCenter.icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(selected || hovered ? OutBuildTheme.signal : .secondary)
                    .frame(width: 44, height: 44)
                    .background(selected || hovered ? OutBuildTheme.signal.opacity(0.12) : Color.primary.opacity(0.045), in: shape)
                    .overlay(shape.strokeBorder(OutBuildTheme.hairline, lineWidth: 1))
                    .overlay(alignment: .topTrailing) {
                        if !center.unseen.isEmpty {
                            Circle().fill(OutBuildTheme.signal).frame(width: 9, height: 9)
                                .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                                .offset(x: 2, y: -2)
                        }
                    }
                    .frame(width: 76)
                Capsule().fill(Color.primary).frame(width: 4, height: selected ? 32 : hovered ? 15 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected)
        .help("OutBuild Agent (⇧⌘A)")
        .accessibilityLabel(center.unseen.isEmpty ? "OutBuild Agent" : "OutBuild Agent, new reply")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - The chat on screen

/// One composer serves both states: in the middle of an empty chat, then at the
/// bottom once there is something to read.
private struct AgentConversation: View {
    @ObservedObject var center: AgentCenter
    let chat: AgentChat
    @State private var composerHeight: CGFloat = 110
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let suggestions = [
        ("What needs me right now?", "tray"), ("What changed this week?", "calendar"),
        ("Which work looks stuck, and why?", "exclamationmark.triangle"), ("Check my projects' health", "stethoscope")
    ]

    var body: some View {
        let empty = chat.messages.isEmpty
        GeometryReader { geo in
            ZStack {
                if !empty {
                    AgentTranscript(center: center, chat: chat, viewport: geo.size.height, bottom: composerHeight)
                        .transition(.opacity)
                }
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if empty { welcome.padding(.bottom, 24).transition(.opacity) }
                    bottomPanel
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
                    if empty {
                        suggestions.padding(.top, 16).transition(.opacity)
                        Spacer(minLength: 0)
                        // Sits a little above the middle, where the eye expects it.
                        Color.clear.frame(height: geo.size.height * 0.08)
                    }
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: empty)
        }
    }

    private var bottomPanel: some View {
        VStack(spacing: 8) {
            if let problem = center.problem {
                ErrorStrip(message: problem) { center.problem = nil }
            }
            if center.phase == .ready {
                AgentComposer(center: center, chat: chat)
            } else {
                connection.padding(18).outbuildFloatingGlassPanel(cornerRadius: 22)
            }
        }
        .outbuildReading()
        .padding(.bottom, 16)
    }

    // MARK: Before the first message

    private var welcome: some View {
        VStack(spacing: 8) {
            Text("What do you want to do?").font(.system(size: 28, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text("It reads your projects, and asks you before it changes anything.").font(.system(size: 15)).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .outbuildReading()
    }

    @ViewBuilder
    private var suggestions: some View {
        if center.phase == .ready {
            let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Self.suggestions, id: \.0) { question, symbol in
                    AgentSuggestion(title: question, symbol: symbol) {
                        center.draft = question
                        center.send()
                    }
                }
            }
            .outbuildReading()
        } else {
            Text("It runs Codex on this Mac with your own ChatGPT plan. What it reads to answer you is sent to OpenAI.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 460).padding(.horizontal, OutBuildMetrics.gutter)
        }
    }

    @ViewBuilder
    private var connection: some View {
        switch center.phase {
        case .idle, .starting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Starting Codex…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        case .missing:
            state("Codex isn't installed", "Install Codex, then check again.") {
                Link("Get Codex", destination: URL(string: "https://developers.openai.com/codex/cli")!)
                    .environment(\.openURL, OpenURLAction { _ in .systemAction })
                Button("Check Again") { Task { await center.reconnect() } }
            }
        case .signedOut:
            state("Sign in to start", "Codex opens ChatGPT's own sign-in page in your browser. OutBuild never sees your password. This sign-in is separate from any other Codex on this Mac.") {
                Button("Sign In with ChatGPT") { Task { await center.signIn() } }
                    .outbuildGlassButton(prominent: true, tint: OutBuildTheme.actionTint)
            }
        case .signingIn:
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text("Finish signing in in your browser.")
                Spacer(minLength: 0)
                Button("Cancel") { Task { await center.cancelSignIn() } }
            }
        case .failed(let message):
            state("The agent stopped", message) {
                Button("Try Again") { Task { await center.reconnect() } }
            }
        case .ready: EmptyView()
        }
    }

    private func state(_ title: String, _ message: String, @ViewBuilder actions: () -> some View) -> some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(message).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            actions().fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AgentSuggestion: View {
    let title: String
    let symbol: String
    let run: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: run) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 18)
                Text(title).font(.system(size: 13.5)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(height: 44)
            .background(hovered ? OutBuildTheme.selectionFill : OutBuildTheme.subtleFill,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// Keeps the newest words in view while the reader is at the end, and leaves the
/// page alone once they scroll up.
@MainActor
final class AgentFollower {
    struct Place: Equatable {
        var offset: CGFloat
        var end: CGFloat
    }

    private(set) var following = true
    private var place = Place(offset: 0, end: 0)
    private var glide: Task<Void, Never>?

    /// Whether the reader is far enough from the end to want a way back.
    var isAway: Bool { !following && place.end - place.offset > 60 }

    func moved(from old: Place, to new: Place, smooth: Bool, scroll: @escaping (CGFloat) -> Void) {
        place = new
        if new.end - new.offset < 4 {
            following = true
        } else if new.offset < old.offset - 0.5, new.end >= old.end {
            following = false
        }
        if following, new.end != old.end { goToEnd(smooth: smooth, scroll: scroll) }
    }

    func goToEnd(smooth: Bool, scroll: @escaping (CGFloat) -> Void) {
        following = true
        guard smooth else { return scroll(place.end) }
        guard glide == nil else { return }
        glide = Task {
            while following, place.end - place.offset > 0.5, !Task.isCancelled {
                scroll(place.offset + max(1, (place.end - place.offset) * 0.18))
                try? await Task.sleep(for: .milliseconds(16))
            }
            glide = nil
        }
    }

    func stop() { glide?.cancel() }
}

private struct AgentTranscript: View {
    @ObservedObject var center: AgentCenter
    let chat: AgentChat
    let viewport: CGFloat
    let bottom: CGFloat
    @State private var position = ScrollPosition()
    @State private var follower = AgentFollower()
    @State private var away = false
    /// The question asked while this chat is on screen. It moves to the top and its
    /// reply fills the space below, so nothing shifts while the reply is read.
    @State private var asked: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let gap: CGFloat = 28
    private static let clearance: CGFloat = 12

    var body: some View {
        let last = chat.messages.lastIndex { $0.role == .person } ?? 0
        ScrollView {
            VStack(alignment: .leading, spacing: Self.gap) {
                ForEach(chat.messages[..<last], content: message)
                VStack(alignment: .leading, spacing: Self.gap) {
                    ForEach(chat.messages[last...], content: message)
                }
                .frame(minHeight: asked == nil ? nil : max(0, viewport - bottom - Self.clearance - 8), alignment: .top)
            }
            .padding(.top, 8)
            .outbuildReading()
        }
        .contentMargins(.bottom, bottom + Self.clearance, for: .scrollContent)
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .onScrollGeometryChange(for: AgentFollower.Place.self) { geometry in
            let insets = geometry.contentInsets
            return .init(offset: geometry.contentOffset.y + insets.top,
                         end: max(0, geometry.contentSize.height + insets.top + insets.bottom - geometry.containerSize.height))
        } action: { old, new in
            follower.moved(from: old, to: new, smooth: !reduceMotion) { position.scrollTo(y: $0) }
            if away != follower.isAway { away = follower.isAway }
        }
        .outbuildScrollEdge()
        .mask {
            // Words fade out as they pass under the composer.
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 36)
                Color.clear.frame(height: max(0, bottom - 36))
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .onChange(of: chat.messages[last].id, initial: true) { old, new in
            guard old != new || center.isWorking(chat) else { return }
            asked = new
            follower.goToEnd(smooth: !reduceMotion) { position.scrollTo(y: $0) }
        }
        .onDisappear { follower.stop() }
        .overlay(alignment: .bottom) {
            if away {
                Button { follower.goToEnd(smooth: !reduceMotion) { position.scrollTo(y: $0) } } label: {
                    Image(systemName: "arrow.down").font(.system(size: 13, weight: .semibold)).frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain).outbuildFloatingGlassCapsule()
                .help("Go to the latest message").accessibilityLabel("Go to the Latest Message")
                .padding(.bottom, bottom + 8)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: away)
    }

    private func message(_ message: AgentMessage) -> some View {
        let isLast = message.id == chat.messages.last?.id
        return AgentMessageView(
            message: message, reveals: message.role == .agent && isLast ? center.revealing : [:],
            canEdit: center.canEdit(message),
            canRetry: message.role == .agent && isLast && message.state != .working && center.phase == .ready,
            edit: { center.edit(message) }, retry: { center.tryAgain() }, revealed: { center.finishRevealing($0) },
            actions: { card in
                AgentCardActions(allow: { center.allow(card, step: $0) }, allowForChat: { center.allowForChat(card) },
                                 decline: { center.decline(card, step: $0) }, answer: { center.answer(card, $0) },
                                 skip: { center.skipQuestion(card) })
            }
        )
        .equatable()
    }
}

/// One message. It is redrawn only when it changes, so long chats stay quick
/// while a reply arrives.
private struct AgentMessageView: View, Equatable {
    let message: AgentMessage
    let reveals: [String: AgentReveal]
    let canEdit: Bool
    let canRetry: Bool
    let edit: () -> Void
    let retry: () -> Void
    let revealed: (String) -> Void
    let actions: (String) -> AgentCardActions

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.message == b.message && a.canEdit == b.canEdit && a.canRetry == b.canRetry
            && a.reveals.mapValues(ObjectIdentifier.init) == b.reveals.mapValues(ObjectIdentifier.init)
    }

    var body: some View {
        if message.role == .person { question } else { reply }
    }

    private var question: some View {
        HStack(alignment: .center, spacing: 6) {
            // Beside the message, so the reply below doesn't move when it appears.
            if canEdit { AgentIconButton(title: "Edit", symbol: "pencil", run: edit) }
            Text(message.text)
                .font(.system(size: 15)).lineSpacing(4)
                .textSelection(.enabled)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(OutBuildTheme.selectionFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 60)
        .accessibilityElement(children: .contain).accessibilityLabel("You")
    }

    private var reply: some View {
        let groups = groups
        let appearing = groups.firstIndex { !Self.isWork($0[0]) && reveals[$0[0].id] != nil }
        // Later parts wait until the text before them has appeared.
        let shown = groups.prefix(appearing.map { $0 + 1 } ?? groups.count)
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(shown, id: \.first!.id) { parts in
                if let card = parts[0].card {
                    AgentCardView(card: card, actions: actions(parts[0].id))
                } else if Self.isWork(parts[0]) {
                    AgentSteps(steps: parts, working: message.state == .working && parts.last?.id == message.parts.last?.id)
                } else {
                    AgentText(text: parts[0].text, complete: parts[0].state != .running, reveal: reveals[parts[0].id],
                              copy: Self.copy) { revealed(parts[0].id) }
                }
            }
            if message.state == .working, appearing == nil, isThinking {
                AgentWorking(title: "Thinking")
            }
            if appearing == nil, message.state != .working {
                if let problem = message.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(OutBuildTheme.halted).textSelection(.enabled)
                } else if message.state == .stopped {
                    Text("You stopped this reply.").foregroundStyle(.secondary)
                }
                HStack(spacing: 2) {
                    if !message.text.isEmpty {
                        AgentIconButton(title: "Copy", symbol: "doc.on.doc", done: "Copied") { Self.copy(message.text) }
                    }
                    if canRetry { AgentIconButton(title: "Try Again", symbol: "arrow.clockwise", run: retry) }
                }
                .padding(.leading, -7)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: appearing == nil)
        .accessibilityElement(children: .contain).accessibilityLabel("OutBuild Agent")
    }

    /// Nothing has arrived yet, or nothing since the person answered a card.
    private var isThinking: Bool {
        guard let last = message.parts.last(where: { !$0.text.isEmpty }) else { return true }
        return last.card.map { !$0.isWaiting && !$0.isRunning } ?? false
    }

    private static func isWork(_ part: AgentMessage.Part) -> Bool { part.kind == .step || part.isNote == true }

    /// Steps in a row, and the notes between them, become one line.
    private var groups: [[AgentMessage.Part]] {
        message.parts.filter { !$0.text.isEmpty }.reduce(into: []) { groups, part in
            if Self.isWork(part), let last = groups.last?.first, Self.isWork(last) {
                groups[groups.count - 1].append(part)
            } else {
                groups.append([part])
            }
        }
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// A reply's text, appearing at an even pace while it arrives.
private struct AgentText: View {
    let text: String
    let complete: Bool
    let reveal: AgentReveal?
    let copy: (String) -> Void
    let revealed: () -> Void
    @AppStorage("dev.outbuild.desktop.readingSize") private var readingSize = 15.0
    @State private var reader = MarkdownReader()
    @State private var height: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let items = reader.items(complete ? text : PartialMarkdown.settled(text))
        if let reveal {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { frame in
                let length = items.reduce(0) { $0 + $1.length }
                let head = reveal.advance(to: frame.date, length: length, complete: complete)
                blocks(items, head: reduceMotion ? nil : head)
                    .onChange(of: frame.date) {
                        if reveal.isFinished(length: length, complete: complete) { revealed() }
                    }
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                // A new line makes room smoothly instead of pushing the page at once.
                if reduceMotion || height == nil { height = new } else { withAnimation(.smooth(duration: 0.3)) { height = new } }
            }
            .frame(height: height, alignment: .top)
            .onChange(of: complete, initial: true) { if reduceMotion, complete { revealed() } }
        } else {
            blocks(items, head: nil)
        }
    }

    private func blocks(_ items: [MarkdownDocumentView.Item], head: Double?) -> some View {
        MarkdownBlocks(items: items, readingSize: readingSize, style: .chat, head: head, onCopyCode: copy)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Keeps what it has already read, so each frame costs nothing and new text costs
/// only its own block.
@MainActor
private final class MarkdownReader {
    private var source: String?
    private var items: [MarkdownDocumentView.Item] = []

    func items(_ text: String) -> [MarkdownDocumentView.Item] {
        guard text != source else { return items }
        source = text
        let blocks = MarkdownDocumentView(markdown: "").parseBlocks(text)
        items = blocks.enumerated().map { index, block in
            index < items.count && items[index].block == block ? items[index] : MarkdownDocumentView.item(block, style: .chat)
        }
        return items
    }
}

private struct AgentIconButton: View {
    let title: String
    let symbol: String
    var done: String?
    let run: () -> Void
    @State private var hovered = false
    @State private var ran = false

    var body: some View {
        Button {
            run()
            ran = done != nil
        } label: {
            Image(systemName: ran ? "checkmark" : symbol)
                .font(.system(size: 12.5)).foregroundStyle(hovered ? .primary : .secondary)
                .frame(width: 28, height: 26)
                .background(hovered ? OutBuildTheme.subtleFill : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(ran ? done ?? title : title).accessibilityLabel(ran ? done ?? title : title)
        .task(id: ran) {
            guard ran else { return }
            try? await Task.sleep(for: .seconds(2))
            ran = false
        }
    }
}

private struct AgentWorking: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "ellipsis").symbolEffect(.variableColor.iterative).accessibilityHidden(true)
            Text(title).lineLimit(1).contentTransition(.opacity)
        }
        .font(.system(size: 13.5)).foregroundStyle(.secondary)
        .animation(.easeOut(duration: 0.2), value: title)
    }
}

/// What it looked at, in one line that opens.
private struct AgentSteps: View {
    let steps: [AgentMessage.Part]
    let working: Bool
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var summary: String {
        let count = steps.filter { $0.kind == .step }.count
        return count == 0 ? "Notes" : count == 1 ? "1 step" : "\(count) steps"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    if working, let last = steps.last {
                        AgentWorking(title: last.text)
                    } else {
                        Text(summary).font(.system(size: 13.5))
                    }
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(steps) { step in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            mark(step).frame(width: 14)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(step.text).fixedSize(horizontal: false, vertical: true)
                                if let detail = step.detail { Text(detail).font(.caption).foregroundStyle(.tertiary) }
                            }
                        }
                    }
                }
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Hairline(axis: .vertical) }
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func mark(_ step: AgentMessage.Part) -> some View {
        if step.kind == .text {
            Image(systemName: "text.alignleft").font(.system(size: 10)).accessibilityLabel("Note")
        } else {
            switch step.state {
            case .running: Image(systemName: "circle.dotted").font(.system(size: 10)).accessibilityLabel("Running")
            case .done: Image(systemName: "checkmark").font(.system(size: 10)).accessibilityLabel("Done")
            case .failed:
                Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(OutBuildTheme.halted).accessibilityLabel("Didn't work")
            }
        }
    }
}

private struct AgentComposer: View {
    @ObservedObject var center: AgentCenter
    let chat: AgentChat
    @FocusState private var focused: Bool

    private var isEmpty: Bool { center.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if center.editing != nil {
                HStack {
                    Text("Editing your message. The reply will be replaced.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { center.cancelEdit() }.buttonStyle(.link)
                }
                .font(.callout)
            }
            TextField(prompt, text: $center.draft, axis: .vertical)
                .font(.system(size: 15))
                .lineLimit(1...10).textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { center.send() }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                    return .handled
                }
                .padding(.horizontal, 4).padding(.top, 2)
                .accessibilityLabel("Message")
            HStack(spacing: 14) {
                scopeMenu
                if !center.models.isEmpty { modelMenu }
                if !center.allowances.isEmpty { allowanceMenu }
                Spacer(minLength: 0)
                sendButton
            }
            .font(.system(size: 12.5)).foregroundStyle(.secondary).tint(.secondary)
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .outbuildFloatingGlassPanel(cornerRadius: 22)
        .onChange(of: center.selection, initial: true) { focused = true }
        .onChange(of: center.editing) { focused = true }
    }

    private var prompt: String {
        if center.needsAnswer(chat) { return "Or answer in your own words" }
        return chat.messages.isEmpty ? "Ask, or say what you want done" : "Reply"
    }

    /// What it may do without asking, and the way to take that back.
    private var allowanceMenu: some View {
        Menu {
            Section("Allowed in this chat") {
                ForEach(center.allowances) { allowance in
                    Button("Ask Again About \(allowance.action.plural.capitalized) in \(allowance.projectName)") { center.stopAllowing(allowance) }
                }
            }
        } label: {
            Label("\(center.allowances.count) allowed", systemImage: "checkmark.shield").lineLimit(1)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("What this chat may do without asking").accessibilityLabel("Allowed without asking")
    }

    private var sendButton: some View {
        // Words can answer a card while the reply waits for it.
        let working = center.isWorking && !(center.needsAnswer(chat) && !isEmpty)
        return Button { working ? center.stop() : center.send() } label: {
            Image(systemName: working ? "stop.fill" : "arrow.up")
                .font(.system(size: working ? 11 : 14, weight: .bold))
                .foregroundStyle(working || !isEmpty ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                .frame(width: 30, height: 30)
                .background(working || !isEmpty ? AnyShapeStyle(OutBuildTheme.actionTint) : AnyShapeStyle(OutBuildTheme.selectionFill), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(working ? KeyboardShortcut.cancelAction : nil)
        .disabled(!working && isEmpty)
        .help(working ? "Stop this reply (Esc)" : "Send (Return)")
        .accessibilityLabel(working ? "Stop" : "Send")
    }

    private var scopeMenu: some View {
        let projects = center.readable(scope: nil)
        return Menu {
            Picker("Projects", selection: Binding(get: { chat.scope }, set: { center.setScope($0) })) {
                Text("All projects").tag(String?.none)
                ForEach(projects, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            Label(center.scopeName(chat.scope), systemImage: "folder").lineLimit(1)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("What this chat may read").accessibilityLabel("Projects this chat may read")
    }

    private var modelMenu: some View {
        let model = center.model(of: chat)
        let effort = chat.effort ?? model?.defaultEffort ?? ""
        return Menu {
            Picker("Model", selection: Binding(get: { model?.id }, set: { id in
                guard let chosen = center.models.first(where: { $0.id == id }) else { return }
                center.setModel(chosen, effort: chosen.efforts.contains(effort) ? effort : chosen.defaultEffort)
            })) {
                ForEach(center.models) { Text($0.name).tag(String?.some($0.id)) }
            }
            .pickerStyle(.inline)
            if let model, !model.efforts.isEmpty {
                Picker("Effort", selection: Binding(get: { effort }, set: { center.setModel(model, effort: $0) })) {
                    ForEach(model.efforts, id: \.self) { Text(Self.name(effort: $0)).tag($0) }
                }
                .pickerStyle(.inline)
            }
        } label: {
            Label([model?.name, Self.name(effort: effort)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                  systemImage: "cpu").lineLimit(1)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Model and effort").accessibilityLabel("Model and effort")
    }

    private static func name(effort: String) -> String { effort == "xhigh" ? "Extra high" : effort.capitalized }
}

// MARK: - Elsewhere in the app

/// The project's own switch for the agent.
struct AgentAccessCard: View {
    @ObservedObject var center: AgentCenter
    let project: DiscoveredProject

    var body: some View {
        SettingsCard("OutBuild Agent") {
            Toggle("Let OutBuild Agent work in this project", isOn: Binding(
                get: { center.allows(project) }, set: { center.setAllowed($0, project) }
            ))
            Text(project.isTeam
                 ? "What it reads is sent to OpenAI, including your teammates' work. Check that your team agrees first."
                 : "What it reads to answer you is sent to OpenAI. It asks you before every change.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
    }
}

/// Starts a chat about something on screen, where the agent may look at it.
struct AskAgentButton: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var center: AgentCenter
    let topic: Workspace.AgentTopic
    var title = "Ask OutBuild Agent"

    init(_ workspace: Workspace, about topic: Workspace.AgentTopic, title: String = "Ask OutBuild Agent") {
        (self.workspace, center, self.topic, self.title) = (workspace, workspace.agent, topic, title)
    }

    var body: some View {
        if let id = workspace.projectID, !center.readable(scope: id).isEmpty {
            Button(title, systemImage: AgentCenter.icon) { workspace.askAgent(about: topic) }
        }
    }
}
