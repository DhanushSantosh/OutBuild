import SwiftUI

/// Native macOS System Settings-style Project Operations hub.
/// Covers `config`, `env *`, `doctor`, `profile *`, `agent-instructions`, `export`,
/// `archive`, `project upgrade`, `project delete`, `init`, `version`, `update`, `completion`, `mcp`, `tui`.
struct ProjectOpsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case env = "Environment"
        case doctor = "Doctor"
        case maintenance = "Maintenance"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var tab: Tab = .overview
    @State private var revealEnvValues = false
    @State private var completionShell = "zsh"
    @State private var completionPreview: String?
    @State private var updateStatus: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                QuietFilterTabs(
                    options: Tab.allCases,
                    selection: $tab,
                    label: \.rawValue,
                    count: {
                        switch $0 {
                        case .env: return workspace.allEnvEntries.count
                        case .doctor: return workspace.doctorReport?.findings?.count ?? 0
                        default: return nil
                        }
                    }
                )
                Spacer()
                if tab == .env {
                    Button("Add Variable") { workspace.activeSheet = .setEnv() }
                        .controlSize(.small)
                } else if tab == .doctor {
                    Button("Re-run Doctor") { Task { await workspace.runDoctor(fix: false) } }
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 11)

            Divider().overlay(OutBuildTheme.hairline)

            Group {
                switch tab {
                case .overview: overviewForm
                case .env: envForm
                case .doctor: doctorForm
                case .maintenance: maintenanceForm
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OutBuildTheme.windowCanvas)
        .task {
            await workspace.loadProjectDiagnostics()
        }
    }

    // MARK: - Overview & Config

    private var overviewForm: some View {
        Form {
            Section("Project") {
                LabeledContent("Directory") {
                    Text(workspace.project?.path ?? "—")
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                }
                if let st = workspace.status {
                    LabeledContent("Connectivity") { Text(st.integrity.connectivity) }
                    LabeledContent("Signed Events") { Text("\(st.integrity.event_count)").monospacedDigit() }
                    LabeledContent("Chain Integrity") {
                        HStack(spacing: 6) {
                            StatusGlyph(status: st.integrity.verified ? "VERIFIED" : "FAILED", size: 11)
                            Text(st.integrity.verified ? "Verified" : "Unverified")
                        }
                    }
                }
                if let settings = workspace.projectSettings {
                    if let lease = settings.default_lease { LabeledContent("Default Lease") { Text(lease) } }
                    if let grace = settings.stale_grace { LabeledContent("Stale Grace") { Text(grace) } }
                    if let ret = settings.active_retention { LabeledContent("Active Retention") { Text(ret) } }
                }
            }

            Section("Local Profiles") {
                if workspace.profiles.isEmpty {
                    Text("No local signing profiles registered for this directory.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(workspace.profiles) { profile in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.actor)
                                    .font(.system(size: 13, weight: .medium))
                                Text(profile.name)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Button("Use in App") {
                                Task { await workspace.selectProfile(profile.id) }
                            }
                            .controlSize(.small)
                            .disabled(workspace.selectedProfile?.id == profile.id)

                            Button("Set CLI Default") {
                                Task { _ = await workspace.setDefaultCLIProfile(profile.name) }
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("Agent Onboarding Instructions") {
                if let guide = workspace.agentInstructionsText, !guide.isEmpty {
                    HStack {
                        Text("Copy project participation guide (`outbuild agent-instructions`)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Copy Guide") {
                            workspace.copyToClipboard(guide, label: "agent instructions")
                        }
                        .controlSize(.small)
                    }
                } else {
                    Text("Loading instructions…").foregroundStyle(.tertiary)
                }
            }

            if let cfg = workspace.resolvedConfigJSON {
                Section("Resolved Configuration") {
                    DisclosureGroup("Inspect JSON (`outbuild config`)") {
                        Text(cfg)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Governed Environment (`env *`)

    private var envForm: some View {
        Form {
            Section {
                Toggle("Reveal values", isOn: $revealEnvValues)
            }

            Section("Governed Environment Variables") {
                if workspace.allEnvEntries.isEmpty {
                    Text("No environment entries recorded yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(workspace.allEnvEntries) { entry in
                        HStack(spacing: 12) {
                            Text(entry.key)
                                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                .frame(minWidth: 140, alignment: .leading)

                            Text(revealEnvValues ? (entry.value ?? "") : "••••••••")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Button("Edit") {
                                workspace.activeSheet = .setEnv(key: entry.key, value: entry.value)
                            }
                            .controlSize(.small)

                            Button("Delete", role: .destructive) {
                                Task { _ = await workspace.deleteEnv(key: entry.key) }
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Project Doctor (`doctor`)

    private var doctorForm: some View {
        Form {
            if let doc = workspace.doctorReport {
                Section("Health Summary") {
                    LabeledContent("Overall") {
                        HStack(spacing: 6) {
                            StatusGlyph(status: doc.healthy == true ? "HEALTHY" : "PENDING", size: 11)
                            Text(doc.healthy == true ? "Healthy" : "Attention Needed")
                        }
                    }
                    if let mode = doc.runtime_mode { LabeledContent("Runtime Mode") { Text(mode) } }
                    if let schema = doc.schema_version { LabeledContent("Schema Version") { Text(schema).font(.system(.body, design: .monospaced)) } }
                    if let bin = doc.binary_version { LabeledContent("CLI Binary") { Text(bin).font(.system(.body, design: .monospaced)) } }
                    if let db = doc.database { LabeledContent("Database") { Text(db).font(.system(size: 11.5, design: .monospaced)) } }
                    if (doc.fixable ?? 0) > 0 {
                        Button("Auto-Fix \(doc.fixable ?? 0) Safe Finding(s)") {
                            Task { await workspace.runDoctor(fix: true) }
                        }
                        .outbuildGlassButton(prominent: true)
                    }
                }

                Section("Findings") {
                    let findings = doc.findings ?? []
                    if findings.isEmpty {
                        Label("No integrity or configuration findings.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(OutBuildTheme.verified)
                    } else {
                        ForEach(findings) { finding in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(finding.code)
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    Text(finding.severity)
                                        .font(.system(size: 11))
                                        .foregroundStyle(OutBuildTheme.statusColor(finding.severity))
                                }
                                Text(finding.message)
                                    .font(.system(size: 12.5))
                                if let g = finding.guidance, !g.isEmpty {
                                    Text(g)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            } else {
                Section("Diagnostics") {
                    ProgressView("Running OutBuild Doctor…")
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Maintenance, Export, Upgrade, Completions & Danger Zone

    private var maintenanceForm: some View {
        Form {
            Section("Export & Archive") {
                HStack {
                    Button("Export JSONL…") { workspace.exportProjectWithPanel(format: "jsonl") }
                    Button("Export Markdown…") { workspace.exportProjectWithPanel(format: "markdown") }
                    Spacer()
                    Button("Archive Completed") {
                        Task { _ = await workspace.archiveProject() }
                    }
                }
            }

            Section("Project Schema Upgrade") {
                HStack {
                    Button("Run Project Upgrade") {
                        Task { _ = await workspace.runProjectUpgrade() }
                    }
                    Spacer()
                    Button("Initialize Another Project…") {
                        workspace.activeSheet = .initProject
                    }
                }
                if let plan = workspace.upgradePlanJSON {
                    DisclosureGroup("Upgrade Plan JSON") {
                        Text(plan)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            Section("CLI Tools & Shell Completions") {
                HStack {
                    Picker("Shell", selection: $completionShell) {
                        ForEach(["zsh", "bash", "fish", "powershell"], id: \.self) { Text($0).tag($0) }
                    }
                    .frame(width: 180)
                    Button("Copy Completion Script") {
                        Task {
                            if let script = try? await OutBuildSystemClient.generateCompletion(shell: completionShell) {
                                workspace.copyToClipboard(script, label: "\(completionShell) completions")
                                completionPreview = "Copied \(completionShell) completion script (\(script.count) chars)."
                            }
                        }
                    }
                    Spacer()
                    Button("Check CLI Update") {
                        Task {
                            do {
                                updateStatus = try await OutBuildSystemClient.checkForCLIUpdate()
                            } catch {
                                updateStatus = error.localizedDescription
                            }
                        }
                    }
                }
                if let msg = completionPreview ?? updateStatus {
                    Text(msg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            Section("Danger Zone") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Delete OutBuild Project State")
                            .font(.system(size: 13, weight: .medium))
                        Text("Permanently removes local OutBuild metadata and event records.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Delete Project…", role: .destructive) {
                        workspace.promptElevated(
                            title: "Delete OutBuild Project",
                            summary: "Permanently delete OutBuild project state in \(workspace.project?.lastPathComponent ?? "this folder").",
                            impact: "Removes OutBuild's local authority database and project metadata. Cannot be undone.",
                            command: ["project", "delete"],
                            destructive: true
                        )
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
