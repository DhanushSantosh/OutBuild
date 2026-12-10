import AppKit
import SwiftUI

struct CommandBrowserView: View {
    @ObservedObject var workspace: Workspace
    @State private var commands: [CatalogCommand] = []
    @State private var profiles: [LocalProfile] = []
    @State private var query = ""
    @State private var selection: String?
    @State private var directory: URL?
    @State private var profileName = ""
    @State private var argumentText = ""
    @State private var result: OutBuildSystemClient.RawOutput?
    @State private var error: String?
    @State private var loading = true
    @State private var running = false

    private var command: CatalogCommand? { commands.first { $0.id == selection } }
    private var folder: URL? { directory ?? workspace.project }
    private var folderProfiles: [LocalProfile] {
        guard let folder else { return [] }
        let path = folder.standardizedFileURL.resolvingSymlinksInPath().path
        return profiles.filter {
            URL(fileURLWithPath: $0.project_root).standardizedFileURL.resolvingSymlinksInPath().path == path
        }
    }
    private var profile: LocalProfile? { folderProfiles.first { $0.name == profileName } }
    private var matches: [CatalogCommand] {
        guard !query.isEmpty else { return commands }
        return commands.filter { $0.path.localizedCaseInsensitiveContains(query) || $0.summary.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationSplitView {
            List(matches, selection: $selection) { entry in
                Text(entry.label)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1)
                    .tag(entry.id)
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Find a command")
            .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 360)
            .disabled(running)
        } detail: {
            if loading {
                ProgressView("Loading CLI commands")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let command {
                detail(command)
            } else if let error {
                ContentUnavailableView {
                    Label("CLI Catalog Unavailable", systemImage: "terminal")
                } description: {
                    Text(error)
                } actions: {
                    Button("Retry") { Task { await reload() } }
                }
            } else {
                ContentUnavailableView("Choose a Command", systemImage: "terminal")
            }
        }
        .task { await reload() }
        .onChange(of: selection) {
            argumentText = ""
            clearResult()
        }
        .onChange(of: folder) {
            useWorkspaceProfile()
            clearResult()
        }
        .onChange(of: profileName) { clearResult() }
    }

    private func detail(_ command: CatalogCommand) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(command.label).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text(command.summary).foregroundStyle(.secondary)
                    Text(command.use).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    if let required = command.required_flags, !required.isEmpty {
                        Text("Required: " + required.map { "--" + $0 }.joined(separator: ", "))
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }

                if command.runnable {
                    Divider()
                    context
                    TextField("Arguments", text: $argumentText, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(2...6)
                        .disabled(running)
                    if command.requires_terminal {
                        Label("This command uses an interactive or long-running Terminal session.", systemImage: "terminal")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    executionControls(command)
                }

                if !command.flags.isEmpty {
                    DisclosureGroup("Command Flags") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(command.flags) { flag in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("--\(flag.name)" + (flag.shorthand.map { ", -\($0)" } ?? "") + "  \(flag.type)")
                                        .font(.system(.callout, design: .monospaced))
                                        .textSelection(.enabled)
                                    Text(flag.usage).font(.callout).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                if let result {
                    Divider()
                    Text("Result · Exit \(result.status)").font(.headline).accessibilityAddTraits(.isHeader)
                    Text(result.stdout.isEmpty && result.stderr.isEmpty ? "The command returned no output." : result.stdout)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                    if !result.stderr.isEmpty {
                        Text(result.stderr).font(.system(.callout, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(32)
        }
    }

    private var context: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Folder") {
                HStack {
                    Text(folder?.lastPathComponent ?? "None")
                        .help(folder?.path ?? "No project folder selected")
                    Button("Choose…", action: chooseFolder)
                    if directory != nil {
                        Button("Use Workspace") { directory = nil }
                    }
                }
            }
            Picker("Signing Profile", selection: $profileName) {
                Text("None").tag("")
                ForEach(folderProfiles) { Text($0.name).tag($0.name) }
            }
        }
        .disabled(running)
    }

    private func executionControls(_ command: CatalogCommand) -> some View {
        HStack {
            if !command.requires_terminal {
                Button("Run", systemImage: "play.fill") { Task { await execute(command) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(running || (command.requires_project && profile == nil)
                        || (command.path == "outbuild init" && folder == nil))
            }
            Button("Open in Terminal", systemImage: "terminal") { Task { await openInTerminal(command) } }
                .disabled(running || (command.requires_project && folder == nil)
                    || (command.path == "outbuild init" && folder == nil))
            if running { ProgressView().controlSize(.small).accessibilityLabel("Running command") }
        }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        clearResult()
        async let knownProfiles = OutBuildSystemClient.fetchGlobalProfiles()
        do {
            commands = try await OutBuildSystemClient.commandCatalog()
            profiles = await knownProfiles?.profiles?.values.map(\.asLocalProfile).sorted { $0.name < $1.name } ?? []
            selection = commands.first { $0.path == "outbuild version" }?.id
            useWorkspaceProfile()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func useWorkspaceProfile() {
        profileName = folderProfiles.first { $0.name == workspace.selectedProfile?.name }?.name ?? ""
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        if panel.runModal() == .OK { directory = panel.url }
    }

    private func clearResult() {
        result = nil
        error = nil
    }

    private func execute(_ command: CatalogCommand) async {
        clearResult()
        running = true
        defer { running = false }
        let target = folder
        let signer = profile
        do {
            let output = try await OutBuildSystemClient.runCatalogCommand(command, input: argumentText, project: target, profile: signer)
            if folder == target && profile == signer { result = output }
            if target == workspace.project { await workspace.refresh() }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func openInTerminal(_ command: CatalogCommand) async {
        clearResult()
        do {
            let arguments = try command.arguments(from: argumentText, useWorkspaceIdentity: false)
            try await ManagedProcessController.launchInTerminal(project: folder, profile: profile, command: arguments)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
