import SwiftUI

struct SettingsView: View {
    @AppStorage("dev.outbuild.desktop.appearance")
    private var appearanceRaw = OutBuildTheme.AppearancePreference.dark.rawValue

    private var cliPath: String {
        OutBuildClient.installedCLI.path
    }

    private var cliAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: cliPath)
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

                Section("OutBuild Core CLI") {
                    LabeledContent("Executable") {
                        Text(cliPath)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    LabeledContent("Status") {
                        StatusPill(
                            label: cliAvailable ? "AVAILABLE" : "MISSING",
                            icon: cliAvailable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                            tint: cliAvailable ? OutBuildTheme.verified : OutBuildTheme.halted
                        )
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("General", systemImage: "gearshape")
            }

            VStack(spacing: 14) {
                OutwardFrameMark(size: 56, animated: true, showTile: true)
                Text("OutBuild Desktop")
                    .font(.title3.weight(.semibold))
                Text("Machined Graphite v3.1 · Signal Aurora · Protocol outbuild/v1")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                HStack(spacing: 16) {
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
        .frame(width: 460, height: 300)
    }
}
