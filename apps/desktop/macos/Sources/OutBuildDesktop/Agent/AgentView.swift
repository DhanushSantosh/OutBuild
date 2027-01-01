import SwiftUI

/// The OutBuild Agent page: saved chats beside the one on screen (RFC 0056).
struct AgentView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var center: AgentCenter
    @State private var browsing = false
    @State private var renaming: AgentChat?
    @State private var newTitle = ""
    @State private var deleting: AgentChat?
    @State private var webPage: URL?

    var body: some View {
        GeometryReader { geo in
            let showList = geo.size.width >= 760
            HStack(spacing: 0) {
                if showList {
                    chatList.frame(width: OutBuildMetrics.listColumn)
                    Hairline(axis: .vertical)
                }
                VStack(spacing: 0) {
                    titleBar(showList: showList)
                    AgentConversation(center: center, chat: center.current)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(OutBuildTheme.windowCanvas)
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
        .onChange(of: workspace.projectID, initial: true) { center.followProject() }
        .onChange(of: workspace.knownProjects) { center.followProject() }
        .onChange(of: center.selection) { browsing = false }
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
        // A reply could carry project details away inside an address, so show all of it first.
        .confirmationDialog("Open this page in your browser?", isPresented: $webPage.isPresent(), presenting: webPage) { page in
            Button("Open Page") { NSWorkspace.shared.open(page) }
        } message: { page in
            Text("The agent wrote this address. Open it only if you recognize it.\n\n\(page.absoluteString)")
        }
    }

    private var chatList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Chats").font(.headline).accessibilityAddTraits(.isHeader)
                Text("\(center.chats.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
            }
            .outbuildBar(gutter: OutBuildMetrics.columnGutter)
            if center.chats.isEmpty {
                Text("No chats yet").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(center.chats, content: row)
                    }
                    .padding(.horizontal, OutBuildMetrics.rowInset).padding(.vertical, 6)
                }
                .outbuildScrollEdge()
            }
        }
    }

    private func row(_ chat: AgentChat) -> some View {
        let selected = center.selection == chat.id
        return Button { center.select(chat.id) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(chat.title).font(.headline).lineLimit(1)
                    Spacer(minLength: 4)
                    if center.isWorking(chat) {
                        ProgressView().controlSize(.mini).accessibilityLabel("Writing a reply")
                    } else {
                        Text(OutBuildDates.shortStamp(chat.updated))
                            .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.tertiary)
                    }
                }
                Text(center.scopeName(chat.scope)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, OutBuildMetrics.rowInset).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? OutBuildTheme.selectionFill : .clear,
                        in: RoundedRectangle(cornerRadius: OutBuildMetrics.rowRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu { chatActions(chat) }
    }

    @ViewBuilder
    private func chatActions(_ chat: AgentChat) -> some View {
        Button("Rename…", systemImage: "pencil") {
            newTitle = chat.title
            renaming = chat
        }
        Button("Delete…", systemImage: "trash", role: .destructive) { deleting = chat }
    }

    private func titleBar(showList: Bool) -> some View {
        HStack(spacing: 12) {
            if !showList {
                Button("Chats (\(center.chats.count))", systemImage: "list.bullet") { browsing = true }
                    .popover(isPresented: $browsing) { chatList.frame(width: 320, height: 420) }
            }
            Text(center.current.title).font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Menu {
                if center.selection != nil { chatActions(center.current) }
                if center.phase == .ready {
                    Divider()
                    Button("Sign Out of ChatGPT") { Task { await center.signOut() } }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .disabled(center.selection == nil && center.phase != .ready)
            .help("Chat options").accessibilityLabel("Chat Options")
        }
        .outbuildBar()
    }
}

private extension Binding {
    /// Whether there is a value, for the alerts and dialogs about it.
    func isPresent<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}

/// The chat on screen, and what to do when it can't be used yet.
private struct AgentConversation: View {
    @ObservedObject var center: AgentCenter
    let chat: AgentChat

    private static let suggestions = [
        "What needs me right now?", "What changed this week?", "Which work looks stuck, and why?",
        "Run the doctor and explain what it finds"
    ]

    var body: some View {
        VStack(spacing: 0) {
            if chat.messages.isEmpty {
                ScrollView { start.padding(.vertical, 48).outbuildReading() }
                    .frame(maxHeight: .infinity)
            } else {
                transcript
            }
            if let problem = center.problem {
                ErrorStrip(message: problem) { center.problem = nil }.outbuildReading().padding(.top, 8)
            }
            if center.phase == .ready {
                AgentComposer(center: center, chat: chat)
            } else if !chat.messages.isEmpty {
                Hairline()
                connection.padding(.vertical, 16).outbuildReading()
            }
        }
    }

    private var transcript: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ForEach(chat.messages) { message in
                    AgentMessageView(
                        message: message, canEdit: center.canEdit(message),
                        canRetry: message.role == .agent && message.id == chat.messages.last?.id
                            && message.state != .working && center.phase == .ready,
                        edit: { center.edit(message) }, retry: { center.tryAgain() }
                    )
                    .equatable()
                }
            }
            .padding(.vertical, 24)
            .outbuildReading()
        }
        .defaultScrollAnchor(.bottom)
        .outbuildScrollEdge()
        .id(chat.id)
    }

    // MARK: Before the first message

    private var start: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: WorkspaceSection.agent.icon)
                .font(.system(size: 30)).foregroundStyle(OutBuildTheme.signal).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Ask about your projects").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text("OutBuild Agent reads tasks, messages, documents and history across your projects, and explains what it finds. It can't change anything.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if center.phase == .ready {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Self.suggestions, id: \.self) { question in
                        Button {
                            center.draft = question
                            center.send()
                        } label: {
                            Text(question).padding(.horizontal, 12).padding(.vertical, 8)
                                .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: OutBuildMetrics.rowRadius, style: .continuous))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                connection
            }
            Text("It runs Codex on this Mac with your own ChatGPT plan. What it reads to answer you is sent to OpenAI. Choose which projects it may read in each project's settings. Team projects start off.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var connection: some View {
        switch center.phase {
        case .idle, .starting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Starting Codex…").foregroundStyle(.secondary)
            }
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
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(message).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) { actions() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One message. It is redrawn only when it changes, so long chats stay quick
/// while a reply arrives.
private struct AgentMessageView: View, Equatable {
    let message: AgentMessage
    let canEdit: Bool
    let canRetry: Bool
    let edit: () -> Void
    let retry: () -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.message == b.message && a.canEdit == b.canEdit && a.canRetry == b.canRetry
    }

    var body: some View {
        if message.role == .person {
            VStack(alignment: .trailing, spacing: 4) {
                Text(message.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(OutBuildTheme.selectionFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                if canEdit { action("Edit", "pencil", edit) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 80)
            .accessibilityElement(children: .contain).accessibilityLabel("You")
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(groups, id: \.first!.id) { parts in
                    if parts[0].kind == .step {
                        AgentSteps(steps: parts)
                    } else {
                        MarkdownDocumentView(markdown: parts[0].text, onCopyCode: copy)
                    }
                }
                if message.state == .working, !message.parts.contains(where: { $0.state == .running }) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Thinking…").foregroundStyle(.secondary)
                    }
                }
                if let problem = message.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(OutBuildTheme.halted).textSelection(.enabled)
                } else if message.state == .stopped {
                    Text("You stopped this reply.").foregroundStyle(.secondary)
                }
                if message.state != .working {
                    HStack(spacing: 14) {
                        if !message.text.isEmpty { action("Copy", "doc.on.doc") { copy(message.text) } }
                        if canRetry { action("Try Again", "arrow.clockwise", retry) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain).accessibilityLabel("OutBuild Agent")
        }
    }

    /// Steps in a row become one line.
    private var groups: [[AgentMessage.Part]] {
        message.parts.reduce(into: []) { groups, part in
            if part.kind == .step, groups.last?.first?.kind == .step {
                groups[groups.count - 1].append(part)
            } else {
                groups.append([part])
            }
        }
    }

    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: run)
            .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct AgentSteps: View {
    let steps: [AgentMessage.Part]
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(steps) { step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        mark(step.state)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(step.text)
                            if let detail = step.detail { Text(detail).font(.caption).foregroundStyle(.tertiary) }
                        }
                    }
                }
            }
            .textSelection(.enabled)
            .padding(.top, 6)
        } label: {
            HStack(spacing: 8) {
                if steps.contains(where: { $0.state == .running }) { ProgressView().controlSize(.mini) }
                Text(steps.last { $0.state == .running }?.text ?? (steps.count == 1 ? steps[0].text : "\(steps.count) steps"))
            }
            .contentShape(Rectangle())
            .onTapGesture { open.toggle() }
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func mark(_ state: AgentMessage.Part.State) -> some View {
        switch state {
        case .running: Image(systemName: "circle.dotted").accessibilityLabel("Running")
        case .done: Image(systemName: "checkmark").accessibilityLabel("Done")
        case .failed: Image(systemName: "xmark").foregroundStyle(OutBuildTheme.halted).accessibilityLabel("Didn't work")
        }
    }
}

private struct AgentComposer: View {
    @ObservedObject var center: AgentCenter
    let chat: AgentChat
    @FocusState private var focused: Bool

    private var isEmpty: Bool { center.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if center.editing != nil {
                HStack {
                    Text("Editing your message. The reply will be replaced.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { center.cancelEdit() }.buttonStyle(.link)
                }
                .font(.callout)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask about your projects…", text: $center.draft, axis: .vertical)
                    .lineLimit(1...8).textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { center.send() }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                        return .handled
                    }
                    .padding(12)
                    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityLabel("Message")
                Group {
                if center.isWorking {
                    Button("Stop", systemImage: "stop.fill") { center.stop() }
                        .labelStyle(.iconOnly).outbuildGlassButton().buttonBorderShape(.circle).controlSize(.large)
                        .keyboardShortcut(.cancelAction).help("Stop this reply (Esc)")
                } else {
                    Button("Send", systemImage: "arrow.up") { center.send() }
                        .labelStyle(.iconOnly).outbuildGlassButton(prominent: true, tint: OutBuildTheme.actionTint)
                        .buttonBorderShape(.circle).controlSize(.large)
                        .disabled(isEmpty).help("Send (Return)")
                }
                }
                .padding(.bottom, 6)
            }
            HStack(spacing: 14) {
                scopeMenu
                if !center.models.isEmpty { modelMenu }
                Spacer(minLength: 0)
                if let usage = center.usage {
                    Text("\(usage.percent)% of plan used").monospacedDigit()
                        .foregroundStyle(usage.percent >= 90 ? OutBuildTheme.caution : .secondary)
                        .help(usage.resets.map { "Resets \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Your ChatGPT plan's limit")
                }
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .outbuildReading()
        .padding(.top, 10).padding(.bottom, 14)
        .overlay(alignment: .top) { Hairline() }
        .onChange(of: center.selection, initial: true) { focused = true }
        .onChange(of: center.editing) { focused = true }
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

/// Details beside a chat: what it may read, and where the chat is kept.
struct AgentInspector: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var center: AgentCenter

    var body: some View {
        let chat = center.current
        VStack(alignment: .leading, spacing: 12) {
            InspectorRow(label: "Started", value: chat.created.formatted(date: .abbreviated, time: .shortened))
            InspectorRow(label: "Runs", value: "Codex")
            InspectorRow(label: "May read", value: center.scopeName(chat.scope))
            if chat.scope == nil {
                ForEach(center.readable(scope: nil), id: \.id) { Text($0.name).font(.system(size: 12.5)) }
            }
            Text("Chats are kept on this Mac. Codex keeps its own copy, which is removed when you delete the chat.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The project's own switch for the agent.
struct AgentAccessCard: View {
    @ObservedObject var center: AgentCenter
    let project: DiscoveredProject

    var body: some View {
        SettingsCard("OutBuild Agent") {
            Toggle("Let OutBuild Agent read this project", isOn: Binding(
                get: { center.allows(project) }, set: { center.setAllowed($0, project) }
            ))
            Text(project.isTeam
                 ? "What it reads is sent to OpenAI, including your teammates' work. Check that your team agrees first."
                 : "What it reads to answer you is sent to OpenAI.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
    }
}

struct AskAboutDoctorButton: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var center: AgentCenter

    var body: some View {
        if let id = workspace.projectID, center.readable(scope: id).isEmpty == false {
            Button("Ask OutBuild Agent to Explain", systemImage: WorkspaceSection.agent.icon) { workspace.askAgentAboutDoctor() }
        }
    }
}
