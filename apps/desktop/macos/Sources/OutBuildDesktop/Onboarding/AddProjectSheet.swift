import AppKit
import SwiftUI

/// What Add Project does with a chosen folder.
enum ProjectFolder: Equatable {
    /// It is an OutBuild project, so it opens.
    case ready
    case needsSetup
    case refused(String)

    static func check(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ProjectFolder {
        let folder = url.standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .refused("That folder no longer exists.")
        }
        if folder.path == "/" || folder.path == "/System/Volumes/Data" {
            return .refused("The whole disk can't be a project. Choose the folder that holds your code.")
        }
        if folder.path == home.standardizedFileURL.resolvingSymlinksInPath().path {
            return .refused("Your home folder can't be a project. Choose the folder that holds your code.")
        }
        return OutBuildSystemClient.inspectPassiveConfig(at: folder).hasConfig ? .ready : .needsSetup
    }
}

/// Refuses a folder while the panel is still open, so another can be chosen.
final class ProjectFolderGate: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, validate url: URL) throws {
        if case .refused(let reason) = ProjectFolder.check(url) {
            throw NSError(domain: "dev.outbuild.desktop", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
        }
    }
}

struct TeamServer: Equatable {
    var url = ""
    var publicKey = ""
    var isComplete: Bool { !url.isEmpty && !publicKey.isEmpty }
    var trimmed: TeamServer {
        TeamServer(url: url.trimmingCharacters(in: .whitespacesAndNewlines),
                   publicKey: publicKey.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Sets up a folder that is not a project yet (RFC 0055).
struct AddProjectSheet: View {
    @ObservedObject var workspace: Workspace
    let folder: URL
    @Environment(\.dismiss) private var dismiss

    @State private var photo: Data?
    @State private var ownerName: String
    @State private var ownerID: String
    @State private var editingOwner: Bool
    @State private var team = false
    @State private var server = TeamServer()

    init(workspace: Workspace, folder: URL) {
        self.workspace = workspace
        self.folder = folder
        let saved = workspace.ownerProfile.profile
        let owner = saved ?? workspace.suggestedOwner
        _ownerName = State(initialValue: owner.name)
        _ownerID = State(initialValue: owner.id)
        _editingOwner = State(initialValue: saved == nil)
    }

    private var owner: OwnerProfile {
        if !editingOwner, let saved = workspace.ownerProfile.profile { return saved }
        return OwnerProfile(id: ownerID.trimmingCharacters(in: .whitespaces),
                            display_name: ownerName.trimmingCharacters(in: .whitespaces))
    }

    private var canCreate: Bool {
        !workspace.busy && workspace.ownerProfile != .loading
            && OwnerProfile.isValidID(owner.id) && OwnerProfile.isValidName(owner.name)
            && (!team || server.trimmed.isComplete)
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Add Project", subtitle: "Set up OutBuild in this folder. Your files are not changed.")
            Form {
                Section {
                    ProjectPhotoWell(name: folder.lastPathComponent, photo: photo.flatMap(NSImage.init(data:))) { photo = $0 }
                    LabeledContent("Project") {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(folder.lastPathComponent).foregroundStyle(.primary)
                            Text((folder.path as NSString).abbreviatingWithTildeInPath)
                                .font(.callout).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                ownerSection
                Section("Where it lives") {
                    Picker("Where it lives", selection: $team) {
                        Text("Just on this Mac").tag(false)
                        Text("With a team server").tag(true)
                    }
                    .pickerStyle(.radioGroup).labelsHidden()
                    if team {
                        TextField("Server address", text: $server.url, prompt: Text("https://outbuild.example.com"))
                        TextField("Server public key", text: $server.publicKey)
                        Text("Ask whoever runs your team's server for both.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped).outbuildScrollEdge()

            SheetFooter(primaryLabel: workspace.busy ? "Creating…" : "Create Project", disabled: !canCreate,
                        onCancel: { dismiss() }) {
                Task {
                    await workspace.createProject(at: folder, owner: owner, server: team ? server.trimmed : nil, photo: photo)
                }
            }
        }
        .frame(width: 520, height: 520)
    }

    @ViewBuilder private var ownerSection: some View {
        if !editingOwner, let saved = workspace.ownerProfile.profile {
            Section {
                LabeledContent("Owner") {
                    HStack(spacing: 10) {
                        Text(saved.name == saved.id ? saved.id : "\(saved.name) (\(saved.id))").foregroundStyle(.primary)
                        Button("Change") { editingOwner = true }.controlSize(.small)
                            .accessibilityLabel("Use another owner for this project")
                    }
                }
            }
        } else {
            Section {
                if workspace.ownerProfile.profile == nil {
                    OwnerProfileFields(name: $ownerName, id: $ownerID)
                } else {
                    TextField("Owner ID", text: $ownerID)
                }
            } header: {
                Text("Owner")
            } footer: {
                Text(ownerNote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var ownerNote: String {
        switch workspace.ownerProfile {
        case .ready(.some): "Used for this project only. It can't be changed later."
        case .ready(nil): "Saved as your owner profile for new projects. A project's owner can't be changed later."
        default: "A project's owner can't be changed later."
        }
    }
}
