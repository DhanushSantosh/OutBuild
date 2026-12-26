import SwiftUI

struct SettingsView: View {
    @AppStorage("dev.outbuild.desktop.appearance")
    private var appearanceRaw = OutBuildTheme.AppearancePreference.system.rawValue

    @AppStorage("dev.outbuild.desktop.showMenuBar")
    private var showMenuBar = true

    @AppStorage("dev.outbuild.desktop.landing") private var landing = "Inbox"
    @AppStorage("dev.outbuild.desktop.showEvidence") private var showEvidence = true
    @AppStorage("dev.outbuild.desktop.readingSize") private var readingSize = 15.0
    @AppStorage("dev.outbuild.desktop.menuPreview") private var menuPreview = true
    @State private var cliVersion: OutBuildSystemClient.CLIVersion?
    @State private var cliVersionLoaded = false
    @State private var updateMessage: String?

    private var cliPath: String { OutBuildClient.installedCLI.path }
    private var cliAvailable: Bool { FileManager.default.isExecutableFile(atPath: cliPath) }
    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.4.0"
        return "Version \(short)"
    }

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
                    Picker("Open projects in", selection: $landing) {
                        ForEach([WorkspaceSection.inbox, .work, .documents, .agents, .overview]) { item in
                            Text(item.rawValue).tag(item.rawValue)
                        }
                    }
                    Toggle("Show linked evidence beside discussions", isOn: $showEvidence)
                    Stepper("Reading size · \(Int(readingSize)) pt", value: $readingSize, in: 13...22)
                }

            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section("System Integration") {
                    Toggle("Show OutBuild in Menu Bar", isOn: $showMenuBar)
                    Toggle("Show request previews in the menu bar", isOn: $menuPreview).disabled(!showMenuBar)
                }

                Section("OutBuild Core CLI") {
                    LabeledContent("Executable") {
                        Text(cliPath)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    LabeledContent("Status") {
                        HStack(spacing: 6) {
                            StatusGlyph(status: cliAvailable ? "ACTIVE" : "OFFLINE", size: 10)
                            Text(cliAvailable ? "Connected" : "Missing")
                                .font(.system(size: 12))
                        }
                    }
                    if let cliVersion {
                        ForEach(cliVersion.details) { detail in
                            LabeledContent(detail.label) {
                                Text(detail.value)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                    } else {
                        LabeledContent("Version", value: cliVersionLoaded ? "Unknown" : "Checking…")
                    }
                    HStack {
                        Button("Check for CLI Update") {
                            Task {
                                do {
                                    updateMessage = try await OutBuildSystemClient.checkForCLIUpdate()
                                } catch {
                                    updateMessage = error.localizedDescription
                                }
                            }
                        }
                        if let updateMessage {
                            Text(updateMessage)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .task {
                cliVersion = await OutBuildSystemClient.fetchVersion()
                cliVersionLoaded = true
            }
            .tabItem {
                Label("Integrations", systemImage: "puzzlepiece.extension")
            }

            Form {
                Section("Navigate") {
                    LabeledContent("Projects", value: "⌘0")
                    LabeledContent("Inbox, Work, Documents", value: "⌘1, ⌘2, ⌘3")
                    LabeledContent("Agents", value: "⌘5")
                    LabeledContent("Search items and commands", value: "⌘K")
                    LabeledContent("Filter this view", value: "⌘F")
                }
                Section("Review") {
                    LabeledContent("Expand linked evidence", value: "⌘E")
                    LabeledContent("Inspector", value: "⌘I")
                    LabeledContent("Review reply before sending", value: "⌘Return")
                    LabeledContent("New item", value: "⌘N")
                }
            }.formStyle(.grouped).tabItem { Label("Shortcuts", systemImage: "keyboard") }

            VStack(spacing: 14) {
                OutwardFrameMark(size: 56, showTile: true)
                Text("OutBuild")
                    .font(.title3.weight(.semibold))
                Text("\(appVersion) · Native macOS · Liquid Glass")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                HStack(spacing: 18) {
                    Link("outbuild.dev", destination: URL(string: "https://outbuild.dev")!)
                    Link("docs.outbuild.dev", destination: URL(string: "https://docs.outbuild.dev")!)
                    Link("GitHub", destination: URL(string: "https://github.com/DhanushSantosh/OutBuild")!)
                }
                .font(.callout)
            }
            .padding(24)
            .tabItem {
                Label("About", systemImage: "info.circle")
            }
        }
        .frame(width: 530, height: 540)
    }
}
