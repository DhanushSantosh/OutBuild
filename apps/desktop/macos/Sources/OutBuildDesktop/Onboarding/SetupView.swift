import SwiftUI

/// First-run setup. The step is saved, so it resumes where it stopped (RFC 0055).
enum SetupStep: String, CaseIterable {
    case welcome, mac, owner, project

    var next: SetupStep? { Self.allCases.firstIndex(of: self).flatMap { Self.allCases.dropFirst($0 + 1).first } }
    var previous: SetupStep? { Self.allCases.firstIndex(of: self).flatMap { $0 > 0 ? Self.allCases[$0 - 1] : nil } }
    var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
}

struct SetupProgress {
    var defaults: UserDefaults = .standard
    private static let key = "dev.outbuild.desktop.setup"
    private static let finished = "finished"

    /// Nil once setup was finished or skipped.
    var step: SetupStep? {
        let saved = defaults.string(forKey: Self.key)
        return saved == Self.finished ? nil : saved.flatMap(SetupStep.init) ?? .welcome
    }

    func save(_ step: SetupStep?) { defaults.set(step?.rawValue ?? Self.finished, forKey: Self.key) }
}

struct SetupView: View {
    @ObservedObject var workspace: Workspace
    let step: SetupStep

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 56)
            PanelSwap(selection: step) {
                Group {
                    switch step {
                    case .welcome: SetupWelcome(workspace: workspace)
                    case .mac: SetupMac(workspace: workspace)
                    case .owner: SetupOwner(workspace: workspace)
                    case .project: SetupProject(workspace: workspace)
                    }
                }
                .frame(maxWidth: 520)
            }
            .padding(.horizontal, 40)
            Spacer(minLength: 24)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: .top)
        .task {
            await workspace.loadOwnerProfile()
            if !workspace.projectsLoaded { await workspace.refreshKnownProjects() }
        }
    }

    private var footer: some View {
        HStack {
            if let previous = step.previous {
                Button("Back") { workspace.goToSetup(previous) }
            }
            Spacer()
            Button("Skip Setup") { workspace.finishSetup() }
                .help("You can come back from the Help menu")
        }
        // Centered in the window, whatever the buttons' widths.
        .overlay {
            HStack(spacing: 7) {
                ForEach(SetupStep.allCases, id: \.self) { item in
                    Circle().fill(item == step ? OutBuildTheme.signal : Color.primary.opacity(0.18))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(step.number) of \(SetupStep.allCases.count)")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 32)
        .frame(height: 64)
    }
}

/// A heading, some content and the button that moves on.
private struct SetupPage<Content: View>: View {
    let symbol: String?
    let title: String
    let text: String
    let action: String
    var disabled = false
    let onContinue: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 22) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 34, weight: .medium))
                    .foregroundStyle(OutBuildTheme.signal).frame(height: 56).accessibilityHidden(true)
            } else {
                OutwardFrameMark(size: 64, showTile: true)
            }
            VStack(spacing: 8) {
                Text(title).font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(text).font(.system(size: 14)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            content()
            Button(action, action: onContinue)
                .outbuildGlassButton(prominent: true, tint: OutBuildTheme.actionTint)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(disabled)
        }
    }
}

/// Rows in one bordered card, like the app's settings.
private struct SetupCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 14) { content() }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OutBuildTheme.subtleFill, in: shape)
            .overlay(shape.strokeBorder(OutBuildTheme.hairline, lineWidth: 1))
    }
}

private struct SetupPoint: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(OutBuildTheme.signal).frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SetupWelcome: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        SetupPage(symbol: nil, title: "Welcome to OutBuild",
                  text: "Run several coding agents on one project without losing track.",
                  action: "Get Started", onContinue: { workspace.goToSetup(.mac) }) {
            SetupCard {
                SetupPoint(symbol: "checklist", title: "Agents take tasks",
                           text: "Each task reserves its files, so two agents never edit the same thing.")
                SetupPoint(symbol: "tray", title: "They write to each other, and to you",
                           text: "Questions, handoffs and reviews arrive in one Inbox.")
                SetupPoint(symbol: "checkmark.shield", title: "You decide what matters",
                           text: "Risky steps wait for your approval, and every change is signed.")
            }
        }
    }
}

private struct SetupMac: View {
    @ObservedObject var workspace: Workspace
    @State private var checking = false

    private var installed: Bool { FileManager.default.isExecutableFile(atPath: OutBuildClient.installedCLI.path) }

    var body: some View {
        SetupPage(symbol: "desktopcomputer", title: "Check this Mac",
                  text: "The app works through OutBuild's command-line tool, which your agents use too.",
                  action: "Continue", disabled: workspace.cliVersion == nil,
                  onContinue: { workspace.goToSetup(.owner) }) {
            SetupCard {
                if let version = workspace.cliVersion {
                    row("ACTIVE", "Command-line tool found", "Version \(version.version)")
                } else if checking {
                    HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Looking for the command-line tool…") }
                } else {
                    row("OFFLINE", installed ? "The command-line tool doesn't answer" : "The command-line tool isn't installed",
                        installed ? "Install it again, then check again." : "The app can't install it for you. The guide takes a few minutes.")
                    HStack {
                        Link("Open Install Guide", destination: URL(string: "https://docs.outbuild.dev/start/install")!)
                        Spacer()
                        Button("Check Again") { Task { await check() } }
                    }
                }
            }
        }
        .task { await check() }
    }

    private func row(_ status: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            StatusGlyph(status: status, size: 12).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    private func check() async {
        checking = true
        await workspace.loadGlobalSystemInfo()
        await workspace.loadOwnerProfile()
        checking = false
    }
}

private struct SetupOwner: View {
    @ObservedObject var workspace: Workspace
    @State private var name = ""
    @State private var id = ""
    @State private var filled = false
    @State private var saving = false
    @State private var problem: String?

    private var draft: OwnerProfile {
        OwnerProfile(id: id.trimmingCharacters(in: .whitespaces), display_name: name.trimmingCharacters(in: .whitespaces))
    }
    private var ready: Bool { filled && workspace.projectsLoaded && !saving }

    var body: some View {
        if workspace.ownerProfile == .unsupported {
            SetupPage(symbol: "person.crop.circle", title: "Your owner profile",
                      text: "This version of the command-line tool can't keep one yet. You will be asked for your name when you add a project.",
                      action: "Continue", onContinue: { workspace.goToSetup(.project) }) { EmptyView() }
        } else {
            SetupPage(symbol: "person.crop.circle", title: "Your owner profile",
                      text: "You own the projects you create. Set this once and new projects use it.",
                      action: "Save and Continue",
                      disabled: !ready || !OwnerProfile.isValidID(draft.id) || !OwnerProfile.isValidName(draft.name),
                      onContinue: save) {
                SetupCard {
                    if filled {
                        Form { OwnerProfileFields(name: $name, id: $id) }
                            .formStyle(.columns)
                            .textFieldStyle(.roundedBorder)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(OutBuildTheme.halted)
                            .font(.callout)
                    }
                    Text("The ID is how agents address you. Projects you already have keep their owner.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .onChange(of: workspace.projectsLoaded && workspace.ownerProfile != .loading, initial: true) { _, loaded in
                guard loaded, !filled else { return }
                let profile = workspace.ownerProfile.profile ?? workspace.suggestedOwner
                name = profile.name
                id = profile.id
                filled = true
            }
        }
    }

    private func save() {
        guard draft != workspace.ownerProfile.profile else { return workspace.goToSetup(.project) }
        saving = true
        problem = nil
        Task {
            do {
                try await workspace.saveOwnerProfile(draft)
                workspace.goToSetup(.project)
            } catch { problem = error.localizedDescription }
            saving = false
        }
    }
}

private struct SetupProject: View {
    @ObservedObject var workspace: Workspace

    private var projects: [DiscoveredProject] { workspace.knownProjects.filter(\.existsOnDisk) }

    var body: some View {
        if projects.isEmpty {
            SetupPage(symbol: "folder.badge.plus", title: "Add your first project",
                      text: "Choose the folder that holds your code. OutBuild adds its own hidden folder and leaves your files alone.",
                      action: "Choose Folder…", onContinue: { workspace.addProject() }) {
                if let error = workspace.error { ErrorStrip(message: error, dismiss: workspace.dismissError) }
                Button("Do This Later") { workspace.finishSetup() }.buttonStyle(.link)
            }
        } else {
            SetupPage(symbol: "checkmark.circle", title: "You're ready",
                      text: "OutBuild already knows \(projects.count == 1 ? "a project" : "\(projects.count) projects") on this Mac.",
                      action: "Finish", onContinue: { workspace.finishSetup() }) {
                SetupCard {
                    ForEach(projects.prefix(4)) { project in
                        HStack(spacing: 12) {
                            ProjectTile(project, size: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(project.name).font(.system(size: 13.5, weight: .semibold))
                                Text(project.compactPath).font(.system(size: 12)).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                    if projects.count > 4 {
                        Text("and \(projects.count - 4) more").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Text("Each project has a short guide in its sidebar.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if let error = workspace.error { ErrorStrip(message: error, dismiss: workspace.dismissError) }
                Button("Add Another Project…") { workspace.addProject() }.buttonStyle(.link)
            }
        }
    }
}
