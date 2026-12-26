import SwiftUI

/// OutBuild's agent skills, and whether this project has the current ones.
struct SkillsView: View {
    @ObservedObject var workspace: Workspace
    @State private var skills: [AgentSkill] = []
    @State private var selection: String?
    @State private var content: String?
    @State private var problem: String?

    private var selected: AgentSkill? { skills.first { $0.name == selection } }

    var body: some View {
        VStack(spacing: 0) {
            installBar
            if let problem {
                ContentUnavailableView("Skills Unavailable", systemImage: "book.closed", description: Text(problem))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    if geo.size.width >= 760 {
                        HStack(spacing: 0) {
                            list.frame(width: OutBuildMetrics.listColumn)
                            Hairline(axis: .vertical)
                            reader
                        }
                    } else {
                        VStack(spacing: 0) {
                            Picker("Skill", selection: $selection) {
                                ForEach(skills) { Text($0.title).tag(Optional($0.name)) }
                            }
                            .outbuildBar()
                            reader
                        }
                    }
                }
            }
        }
        .task(id: workspace.project) { await load() }
        .task(id: selection) { await loadContent() }
    }

    private var installBar: some View {
        HStack(spacing: 8) {
            switch workspace.skillsAreCurrent {
            case true?:
                Label("This project has the current skills", systemImage: "checkmark.circle")
            case false?:
                Label("This project's skills are missing or out of date", systemImage: "exclamationmark.circle")
            case nil:
                Text(problem == nil ? "Checking this project's skills…" : "")
            }
            Spacer()
            Button("Install Skills") {
                Task { await workspace.installSkills() }
            }
            .controlSize(.small)
            .disabled(workspace.skillsAreCurrent != false || workspace.busy)
            .help("Writes OutBuild's skills to .agents/skills and .claude/skills in this project")
        }
        .font(.system(size: 12.5))
        .foregroundStyle(.secondary)
        .outbuildBar()
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(skills) { skill in
                    Button { selection = skill.name } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(skill.title).font(.headline)
                            Text(skill.description)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, OutBuildMetrics.rowInset)
                        .padding(.vertical, 8)
                        .background(
                            selection == skill.name ? OutBuildTheme.selectionFill : .clear,
                            in: RoundedRectangle(cornerRadius: OutBuildMetrics.rowRadius, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == skill.name ? .isSelected : [])
                }
            }
            .padding(OutBuildMetrics.rowInset)
        }
        .outbuildScrollEdge(.top)
    }

    private var reader: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let selected {
                    Text(selected.title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    Text("\(selected.name)  ·  Version \(selected.version)")
                        .font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
                    Text(selected.description).foregroundStyle(.secondary)
                    Hairline()
                }
                if let content {
                    MarkdownDocumentView(markdown: AgentSkill.instructions(in: content))
                }
            }
            .frame(maxWidth: OutBuildMetrics.reading, alignment: .leading)
            .padding(OutBuildMetrics.gutter)
            .frame(maxWidth: .infinity)
        }
        .outbuildScrollEdge(.top)
        .background(OutBuildTheme.editorialCanvas)
    }

    private func load() async {
        guard let client = workspace.client else { return }
        problem = nil
        do {
            skills = try await client.fetchSkills()
            if selected == nil { selection = skills.first?.name }
            await workspace.checkSkills()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func loadContent() async {
        content = nil
        guard let selection, let client = workspace.client else { return }
        let text = try? await client.fetchSkillContent(selection)
        if !Task.isCancelled { content = text }
    }
}
