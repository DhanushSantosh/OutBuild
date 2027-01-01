import SwiftUI

/// Native macOS System Settings-style Project Operations hub.
/// Covers `config`, `doctor`, `profile *`, `agent-instructions`, `export`,
/// `archive`, `project delete`.
struct ProjectOpsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case doctor = "Doctor"
        case maintenance = "Maintenance"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    private var tab: Tab { workspace.projectTab }
    @ObservedObject private var photos = ProjectPhotos.shared
    @State private var verifyFrom = ""
    @State private var verifyTo = ""

    var body: some View {
        VStack(spacing: 0) {
            PageHeading(workspace.page.rawValue, "Manage this project, check its health or perform maintenance.")
            HStack {
                QuietFilterTabs(
                    options: Tab.allCases,
                    selection: $workspace.projectTab,
                    label: \.rawValue,
                    count: {
                        switch $0 {
                        case .doctor: return workspace.doctorReport?.findings?.count ?? 0
                        default: return nil
                        }
                    }
                )
                Spacer()
            }
            .outbuildBar()

            PanelSwap(selection: tab) {
                switch tab {
                case .overview: overviewForm
                case .doctor: doctorForm
                case .maintenance: maintenanceForm
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OutBuildTheme.windowCanvas)
        .task {
            await workspace.loadProjectDiagnostics()
        }
        .onChange(of: tab, initial: true) {
            if tab == .doctor { workspace.recordHistoryCheck() }
        }
    }

    // MARK: - Overview & Config

    private var overviewForm: some View {
        SettingsColumns {
            SettingsCard("Project") {
                ProjectPhotoWell(name: workspace.project?.lastPathComponent ?? "Project",
                                 photo: photos.image(for: workspace.projectID), size: 56,
                                 onChange: workspace.changeProjectPhoto)
                    .padding(.vertical, 6)
                LabeledContent("Directory") {
                    Text(workspace.project?.path ?? "—")
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                }
                if let settings = workspace.projectSettings {
                    if let lease = settings.default_lease { LabeledContent("Default Lease") { Text(lease) } }
                    if let grace = settings.stale_grace { LabeledContent("Stale Grace") { Text(grace) } }
                    if let ret = settings.active_retention { LabeledContent("Active Retention") { Text(ret) } }
                }
            }
        } trailing: {
            if let item = workspace.knownProjects.first(where: { $0.projectID != nil && $0.projectID == workspace.projectID }) {
                AgentAccessCard(center: workspace.agent, project: item)
            }
            SettingsCard("Agent Onboarding Instructions") {
                if let guide = workspace.agentInstructionsText, !guide.isEmpty {
                    HStack {
                        Text("The guide agents read before they work in this project.")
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
        } footer: {
            if let cfg = workspace.resolvedConfigJSON {
                SettingsCard("Resolved Configuration") {
                    DisclosureGroup("Show Configuration") {
                        Text(cfg)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    // MARK: - Project Doctor (`doctor`)

    /// Empty fields mean the first and the latest event.
    private var verifyRange: (from: UInt64, to: UInt64)? {
        func number(_ text: String, empty: UInt64) -> UInt64? {
            let text = text.trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? empty : UInt64(text).flatMap { $0 > 0 ? $0 : nil }
        }
        guard let from = number(verifyFrom, empty: 1), let to = number(verifyTo, empty: 0),
              to == 0 || to >= from else { return nil }
        return (from, to)
    }

    private var doctorForm: some View {
        SettingsColumns {
            if let integrity = workspace.status?.integrity {
                SettingsCard("Signed history") {
                    LabeledContent("Integrity", value: integrity.verified ? "Verified" : "Unverified")
                    LabeledContent("Events", value: String(integrity.event_count))
                    LabeledContent("Connection", value: integrity.connectivity)
                    if let check = workspace.verification {
                        LabeledContent("Last check") {
                            HStack(spacing: 6) {
                                StatusGlyph(status: check.verified ? "VERIFIED" : "FAILED", size: 11)
                                Text(check.verified ? "\(check.events) events verified" : "Verification failed")
                            }
                        }
                    }
                    Button("Verify signed history") { workspace.jump(to: .verifyHistory) }
                        .disabled(workspace.busy)
                        .guideSpot(.verify, in: workspace)
                    HStack(spacing: 8) {
                        Text("Events")
                        TextField("From", text: $verifyFrom, prompt: Text("1"))
                            .frame(width: 72).accessibilityLabel("First event to verify")
                        Text("to")
                        TextField("To", text: $verifyTo, prompt: Text("latest"))
                            .frame(width: 72).accessibilityLabel("Last event to verify")
                        Spacer()
                        Button("Verify Range") {
                            if let range = verifyRange { Task { await workspace.verify(from: range.from, to: range.to) } }
                        }
                        .disabled(verifyRange == nil || workspace.busy)
                    }
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                }
            }
        } trailing: {
            if let doc = workspace.doctorReport {
                SettingsCard("Health Summary") {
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
                    AskAboutDoctorButton(workspace: workspace, center: workspace.agent)
                    if (doc.fixable ?? 0) > 0 {
                        Button("Auto-Fix \(doc.fixable ?? 0) Safe Finding(s)") {
                            Task { await workspace.runDoctor(fix: true) }
                        }
                        .outbuildGlassButton(prominent: true)
                    }
                }
            } else {
                SettingsCard("Diagnostics") {
                    ProgressView("Running OutBuild Doctor…")
                }
            }
        } footer: {
            if let doc = workspace.doctorReport {
                SettingsCard("Findings") {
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
                                Text(AppWording.adapt(finding.message))
                                    .font(.system(size: 12.5))
                                if let g = finding.guidance, !g.isEmpty {
                                    Text(AppWording.adapt(g))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Maintenance, Export & Danger Zone

    private var maintenanceForm: some View {
        SettingsColumns {
            SettingsCard("Export & Archive") {
                HStack {
                    Button("Export JSONL…") { workspace.exportProjectWithPanel(format: "jsonl") }
                    Button("Export Markdown…") { workspace.exportProjectWithPanel(format: "markdown") }
                }
                Button("Archive Completed") {
                    Task { _ = await workspace.archiveProject() }
                }
            }
        } trailing: {
            SettingsCard("Danger Zone") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Delete OutBuild Project")
                            .font(.system(size: 13, weight: .medium))
                        Text("Permanently removes local OutBuild metadata and event records.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Delete Project…", role: .destructive) {
                        workspace.promptElevated(SigningRequest(
                            title: "Delete OutBuild Project",
                            summary: "Permanently delete OutBuild project state in \(workspace.project?.lastPathComponent ?? "this folder").",
                            impact: "Deletes the project's tasks, messages, documents and history. Your code is not touched. There is no backup.",
                            command: ["project", "delete"], action: "project.delete", target: nil,
                            destructive: true
                        ))
                    }
                    .outbuildGlassButton(prominent: true, tint: OutBuildTheme.dangerTint)
                }
            }
        } footer: {
            EmptyView()
        }
    }
}
