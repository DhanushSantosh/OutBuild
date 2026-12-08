import SwiftUI

struct SettingsView: View {
    @AppStorage("dev.outbuild.desktop.appearance")
    private var appearanceRaw = OutBuildTheme.AppearancePreference.system.rawValue

    @AppStorage("dev.outbuild.desktop.showMenuBar")
    private var showMenuBar = true

    private var cliPath: String {
        OutBuildClient.installedCLI.path
    }

    private var cliAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: cliPath)
    }

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.0"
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
                        StatusDotLabel(status: cliAvailable ? "ACTIVE" : "OFFLINE")
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("General", systemImage: "gearshape")
            }

            VStack(spacing: 14) {
                OutwardFrameMark(size: 56, animated: true, showTile: true)
                Text("OutBuild")
                    .font(.title3.weight(.semibold))
                Text("\(appVersion) · Machined Graphite v3.1 · Liquid Glass")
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
        .frame(width: 470, height: 340)
    }
}
