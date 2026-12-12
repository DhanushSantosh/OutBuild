import SwiftUI

enum DesktopPreferences {
    static let restoreProject = "dev.outbuild.desktop.restoreProject"
    static let landing = "dev.outbuild.desktop.projectLanding"
    static let preferCLI = "dev.outbuild.desktop.searchPreferCLI"
    static let largerText = "dev.outbuild.desktop.largerWorkspaceText"
}

struct SettingsView: View {
    enum Page: String, CaseIterable, Identifiable {
        case general = "General"
        case appearance = "Appearance"
        case navigation = "Navigation"
        case tools = "CLI & About"

        var id: Self { self }
        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .appearance: "circle.lefthalf.filled"
            case .navigation: "arrow.up.left.and.arrow.down.right"
            case .tools: "terminal"
            }
        }
    }

    @AppStorage("dev.outbuild.desktop.appearance")
    private var appearance = OutBuildTheme.AppearancePreference.system.rawValue
    @AppStorage("dev.outbuild.desktop.showMenuBar") private var showMenuBar = true
    @AppStorage(DesktopPreferences.restoreProject) private var restoreProject = false
    @AppStorage(DesktopPreferences.landing) private var landing = WorkspaceSection.overview.rawValue
    @AppStorage(DesktopPreferences.preferCLI) private var preferCLI = false
    @AppStorage(DesktopPreferences.largerText) private var largerText = false

    @State private var page: Page = .general
    @State private var cliVersion = "Checking…"
    @State private var updateMessage: String?
    @State private var checkingUpdate = false

    private var cliURL: URL { OutBuildClient.installedCLI }
    private var cliAvailable: Bool { FileManager.default.isExecutableFile(atPath: cliURL.path) }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings Category", selection: $page) {
                ForEach(Page.allCases) { candidate in
                    Label(candidate.rawValue, systemImage: candidate.symbol).tag(candidate)
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 24)
            .padding(.vertical, 15)
            Divider()
            Form {
                switch page {
                case .general:
                    Section("Startup") {
                        Toggle("Reopen Last Project", isOn: $restoreProject)
                        Text("Reopened projects start read-only.")
                            .foregroundStyle(.secondary)
                    }
                    Section("Integration") {
                        Toggle("Show OutBuild in Menu Bar", isOn: $showMenuBar)
                    }
                case .appearance:
                    Section("Appearance") {
                        Picker("Theme", selection: $appearance) {
                            ForEach(OutBuildTheme.AppearancePreference.allCases) { mode in
                                Text(mode.label).tag(mode.rawValue)
                            }
                        }
                    }
                    Section("Reading") {
                        Toggle("Use Larger Workspace Text", isOn: $largerText)
                        Text("Larger text gives Inbox and Documents one full-width pane at a time.")
                            .foregroundStyle(.secondary)
                    }
                case .navigation:
                    Section("Projects") {
                        Picker("Open Projects to", selection: $landing) {
                            ForEach([WorkspaceSection.overview, .inbox, .work]) { section in
                                Text(section.rawValue).tag(section.rawValue)
                            }
                        }
                    }
                    Section("Search") {
                        Toggle("Start Global Search in CLI Commands", isOn: $preferCLI)
                        LabeledContent("Global Search", value: "⌘K")
                        LabeledContent("Filter the Current View", value: "⌘F")
                    }
                case .tools:
                    Section("OutBuild CLI") {
                        LabeledContent("Status", value: cliAvailable ? "Available" : "Missing")
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Executable")
                            Text(cliURL.path).font(.callout.monospaced()).textSelection(.enabled)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text("CLI Version")
                            Text(cliVersion).font(.callout.monospaced()).textSelection(.enabled)
                        }
                        Button("Check for CLI Update") {
                            Task { await checkForUpdate() }
                        }
                        .disabled(checkingUpdate || !cliAvailable)
                        if let updateMessage {
                            Text(updateMessage).textSelection(.enabled)
                        }
                    }
                    Section("OutBuild for macOS") {
                        Link("OutBuild Documentation", destination: URL(string: "https://docs.outbuild.dev")!)
                    }
                    .task { cliVersion = await OutBuildSystemClient.fetchVersion() }
                }
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 350, idealWidth: 490, minHeight: 260, idealHeight: 390)
    }

    private func checkForUpdate() async {
        checkingUpdate = true
        defer { checkingUpdate = false }
        do {
            updateMessage = try await OutBuildSystemClient.checkForCLIUpdate()
        } catch {
            updateMessage = error.localizedDescription
        }
    }
}
