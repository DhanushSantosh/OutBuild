import SwiftUI

/// Apple Notes / Craft inspired 3-column reading & authoring workspace covering
/// Governed Documents, Local Drafts, and Verified Artifacts.
struct DocumentsView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case docs = "Docs"
        case decisions = "Decisions"
        case drafts = "Drafts"
        case artifacts = "Artifacts"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    private var mode: Mode { workspace.documentMode }
    @State private var browsing = false
    @State private var notifyDocID: String?
    @State private var supersedeDocID: String?

    private var decisionDocs: [GovernedDocument] {
        workspace.allDocuments.filter { $0.tagList.contains("decision") }
    }

    private var filteredDocs: [GovernedDocument] {
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let docs = mode == .decisions ? decisionDocs : workspace.allDocuments
        guard !q.isEmpty else { return docs }
        return docs.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
                || $0.cleanBody.localizedCaseInsensitiveContains(q)
        }
    }

    private var selectedDoc: GovernedDocument? {
        if let id = workspace.selectedDocumentID, let found = filteredDocs.first(where: { $0.id == id }) {
            return found
        }
        return filteredDocs.first
    }

    private var selectedDraft: LocalDraft? {
        if let id = workspace.selectedDraftID, let found = workspace.drafts.first(where: { $0.id == id }) {
            return found
        }
        return workspace.drafts.first
    }

    private var selectedArtifact: DetailedArtifact? {
        if let id = workspace.selectedArtifactID, let found = workspace.allArtifacts.first(where: { $0.id == id }) {
            return found
        }
        return workspace.allArtifacts.first
    }

    private enum ReadingPanel: Hashable {
        case document(String?), draft(String?), artifact(String?)
    }

    private var readingPanel: ReadingPanel {
        switch mode {
        case .docs, .decisions: .document(selectedDoc?.id)
        case .drafts: .draft(selectedDraft?.id)
        case .artifacts: .artifact(selectedArtifact?.id)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 760
            HStack(spacing: 0) {
                if !narrow {
                    listColumn.frame(width: OutBuildMetrics.listColumn)
                    Hairline(axis: .vertical)
                }
                VStack(spacing: 0) {
                    if narrow {
                        Button("Browse \(workspace.page.rawValue)", systemImage: "sidebar.left") { browsing = true }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .outbuildBar()
                            .popover(isPresented: $browsing) { listColumn.frame(width: 340, height: 420) }
                    }
                    PanelSwap(selection: readingPanel) {
                        detailCanvas.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .onChange(of: workspace.selectedDocumentID) { browsing = false }
        .onChange(of: workspace.selectedDraftID) { browsing = false }
        .onChange(of: workspace.selectedArtifactID) { browsing = false }
        .background(OutBuildTheme.editorialCanvas)
        .sheet(item: Binding(
            get: { notifyDocID.map(DocIDBox.init) },
            set: { notifyDocID = $0?.id }
        )) { box in
            NotifyDocumentSheet(workspace: workspace, docID: box.id)
        }
        .sheet(item: Binding(
            get: { supersedeDocID.map(DocIDBox.init) },
            set: { supersedeDocID = $0?.id }
        )) { box in
            SupersedeDocumentSheet(workspace: workspace, docID: box.id)
        }
    }

    // MARK: - List Column

    private var listColumn: some View {
        VStack(spacing: 0) {
            PageHeading(workspace.page.rawValue, mode == .decisions ? "Open contracts in Inbox or review a decision." : "Read, edit or recover a draft.", gutter: OutBuildMetrics.columnGutter)
            HStack {
                QuietFilterTabs(
                    options: Mode.allCases,
                    selection: $workspace.documentMode,
                    label: \.rawValue,
                    count: {
                        switch $0 {
                        case .docs: return workspace.allDocuments.count
                        case .decisions: return decisionDocs.count
                        case .drafts: return workspace.drafts.count
                        case .artifacts: return workspace.allArtifacts.count
                        }
                    }
                )
                Spacer()
                Button {
                    switch mode {
                    case .docs, .decisions: workspace.activeSheet = .createDocument
                    case .drafts: workspace.activeSheet = .saveDraft()
                    case .artifacts: workspace.addArtifactFromPanel()
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("New \(mode.rawValue.dropLast())")
            }
            .outbuildBar(gutter: OutBuildMetrics.columnGutter)

            switch mode {
            case .docs, .decisions:
                if mode == .decisions {
                    Menu("Contracts in Inbox") {
                        let contracts = workspace.allInboxEntries.filter { $0.kind == "CONTRACT" }
                        if contracts.isEmpty { Text("No contracts") }
                        ForEach(contracts) { entry in
                            Button(entry.title) { workspace.jump(to: .inbox(entry.id)) }
                        }
                    }
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, OutBuildMetrics.columnGutter).padding(.top, OutBuildMetrics.rowInset)
                }
                docsList
            case .drafts:
                draftsList
            case .artifacts:
                artifactsList
            }
        }
        .background(OutBuildTheme.windowCanvas)
    }

    @ViewBuilder
    private var docsList: some View {
        if filteredDocs.isEmpty {
            ContentUnavailableView("No Documents", systemImage: "doc.text", description: Text("Create a governed spec with ⌘N."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(filteredDocs) { doc in
                        let selected = selectedDoc?.id == doc.id
                        Button {
                            workspace.jump(to: .document(doc.id))
                            browsing = false
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(doc.title).font(.headline)
                                    Spacer()
                                    Text("v\(doc.version ?? 1)")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                }
                                HStack {
                                    Text(doc.id)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(OutBuildDates.shortStamp(doc.updatedDate))
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, OutBuildMetrics.rowInset)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? OutBuildTheme.selectionFill : Color.clear, in: RoundedRectangle(cornerRadius: OutBuildMetrics.rowRadius, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, OutBuildMetrics.rowInset)
                .padding(.vertical, 6)
            }
            .outbuildScrollEdge()
        }
    }

    @ViewBuilder
    private var draftsList: some View {
        if workspace.drafts.isEmpty {
            ContentUnavailableView("No Local Drafts", systemImage: "note.text", description: Text("Save a local scratch draft before publishing."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(workspace.drafts) { draft in
                        let selected = selectedDraft?.id == draft.id
                        Button {
                            workspace.selectedDraftID = draft.id
                            browsing = false
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(draft.id)
                                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(draft.kind)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Text(OutBuildDates.shortStamp(draft.updatedDate))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, OutBuildMetrics.rowInset)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? OutBuildTheme.selectionFill : Color.clear, in: RoundedRectangle(cornerRadius: OutBuildMetrics.rowRadius, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, OutBuildMetrics.rowInset)
                .padding(.vertical, 6)
            }
            .outbuildScrollEdge()
        }
    }

    @ViewBuilder
    private var artifactsList: some View {
        if workspace.allArtifacts.isEmpty {
            ContentUnavailableView("No Artifacts", systemImage: "shippingbox", description: Text("Add a file artifact to track its SHA-256 integrity."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(workspace.allArtifacts) { art in
                        let selected = selectedArtifact?.id == art.id
                        Button {
                            workspace.selectedArtifactID = art.id
                            browsing = false
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(art.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(art.formattedSize)
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                Text(String(art.sha256.prefix(16)) + "…")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, OutBuildMetrics.rowInset)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? OutBuildTheme.selectionFill : Color.clear, in: RoundedRectangle(cornerRadius: OutBuildMetrics.rowRadius, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, OutBuildMetrics.rowInset)
                .padding(.vertical, 6)
            }
            .outbuildScrollEdge()
        }
    }

    // MARK: - Editorial Reading Canvas

    @ViewBuilder
    private var detailCanvas: some View {
        switch mode {
        case .docs, .decisions:
            if let doc = selectedDoc {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text("Version \(doc.version ?? 1)")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                if let author = doc.author {
                                    Text("·").foregroundStyle(.tertiary)
                                    ProviderMark(actor: author, size: 18)
                                    Text(author).font(.system(size: 12)).foregroundStyle(.secondary)
                                }
                                if let date = doc.updatedDate {
                                    Text("·").foregroundStyle(.tertiary)
                                    Text(date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Edit") { workspace.activeSheet = .editDocument(id: doc.id) }
                                    .controlSize(.small)
                                Menu {
                                    Button("Notify Recipients…") { notifyDocID = doc.id }
                                    Button("Supersede Document…") { supersedeDocID = doc.id }
                                    Divider()
                                    Button("Copy Markdown") { workspace.copyToClipboard(doc.cleanBody, label: doc.title) }
                                    Button("Inspect Provenance") { workspace.showInspector = true }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.secondary)
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()
                            }

                            Text(doc.title)
                                .font(.system(size: 28, weight: .semibold, design: .serif))
                                .textSelection(.enabled)
                        }

                        Hairline()

                        MarkdownDocumentView(markdown: doc.cleanBody) { code in
                            workspace.copyToClipboard(code, label: "code")
                        }
                    }
                    .outbuildReading()
                    .padding(.vertical, OutBuildMetrics.gutter)
                }
                .outbuildScrollEdge(canvas: OutBuildTheme.editorialCanvas).id(doc.id)
            } else {
                ContentUnavailableView {
                    Label("No document selected", systemImage: "doc.text")
                } actions: {
                    Button("New Document…") { workspace.activeSheet = .createDocument }
                }
            }

        case .drafts:
            if let draft = selectedDraft {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(draft.id)
                                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                                Text("Local \(draft.kind) draft · Non-authoritative")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Edit Draft") { workspace.activeSheet = .saveDraft(existingID: draft.id) }
                            Button("Delete", role: .destructive) {
                                Task { _ = await workspace.deleteDraft(id: draft.id) }
                            }
                        }
                        Hairline()
                        MarkdownDocumentView(markdown: draft.editableText) { code in
                            workspace.copyToClipboard(code, label: "draft")
                        }
                    }
                    .outbuildReading()
                    .padding(.vertical, OutBuildMetrics.gutter)
                }
                .outbuildScrollEdge(canvas: OutBuildTheme.editorialCanvas)
            } else {
                ContentUnavailableView("Select or Create a Draft", systemImage: "note.text")
            }

        case .artifacts:
            if let art = selectedArtifact {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(art.name)
                                    .font(.system(size: 20, weight: .semibold))
                                Text("\(art.media_type) · \(art.formattedSize)")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Verify Integrity") {
                                Task { _ = await workspace.verifyArtifact(sha256: art.sha256) }
                            }
                            .outbuildGlassButton(prominent: true)
                        }
                        Hairline()
                        InspectorRow(label: "SHA-256", value: art.sha256, monospaced: true, onCopy: workspace.copyToClipboard)
                        if let storage = art.storage {
                            InspectorRow(label: "Storage", value: storage, monospaced: true)
                        }
                        if let date = art.createdDate {
                            InspectorRow(label: "Added", value: date.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                    .outbuildReading()
                    .padding(.vertical, OutBuildMetrics.gutter)
                }
                .outbuildScrollEdge(canvas: OutBuildTheme.editorialCanvas)
            } else {
                ContentUnavailableView("No Artifact Selected", systemImage: "shippingbox")
            }
        }
    }
}

private struct DocIDBox: Identifiable { let id: String }

private struct NotifyDocumentSheet: View {
    @ObservedObject var workspace: Workspace
    let docID: String
    @Environment(\.dismiss) private var dismiss
    @State private var principals = ""

    var body: some View {
        VStack(spacing: 14) {
            Text("Notify Principals for \(docID)")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            TextField("Comma-separated actor IDs", text: $principals)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Send Notification") {
                    let list = principals.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    Task {
                        if await workspace.notifyDocument(id: docID, principals: list) { dismiss() }
                    }
                }
                .outbuildGlassButton(prominent: true)
                .disabled(principals.isEmpty)
            }
        }
        .padding(OutBuildMetrics.sheet)
        .frame(width: 400)
    }
}

private struct SupersedeDocumentSheet: View {
    @ObservedObject var workspace: Workspace
    let docID: String
    @Environment(\.dismiss) private var dismiss
    @State private var replacementID = ""

    var body: some View {
        VStack(spacing: 14) {
            Text("Supersede \(docID)")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            TextField("Replacement document ID", text: $replacementID)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Supersede") {
                    Task {
                        if await workspace.supersedeDocument(id: docID, replacementID: replacementID) { dismiss() }
                    }
                }
                .outbuildGlassButton(prominent: true)
                .disabled(replacementID.isEmpty)
            }
        }
        .padding(OutBuildMetrics.sheet)
        .frame(width: 400)
    }
}
