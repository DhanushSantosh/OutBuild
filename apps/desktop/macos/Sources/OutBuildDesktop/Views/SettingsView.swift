import SwiftUI

struct SettingsView: View {
    @AppStorage("dev.outbuild.desktop.appearance")
    private var appearanceRaw = OutBuildTheme.AppearancePreference.system.rawValue

    @AppStorage("dev.outbuild.desktop.showMenuBar")
    private var showMenuBar = true

    @State private var cliVersion = "Checking…"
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

                Section("System Integration") {
                    Toggle("Show OutBuild in Menu Bar", isOn: $showMenuBar)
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
                    LabeledContent("CLI Version") {
                        Text(cliVersion)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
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
                                .lineLimit(2)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .task { cliVersion = await OutBuildSystemClient.fetchVersion() }
            .tabItem {
                Label("General", systemImage: "gearshape")
            }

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
        .frame(width: 480, height: 370)
    }
}
