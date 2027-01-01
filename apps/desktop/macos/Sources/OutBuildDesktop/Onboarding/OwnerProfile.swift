import SwiftUI

/// Who owns new projects on this Mac (RFC 0055). It is a name, never a key:
/// each project still creates its own signing keys.
struct OwnerProfile: Codable, Hashable, Sendable {
    var id: String
    var display_name: String?

    var name: String {
        let name = (display_name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? id : name
    }

    /// The rule the CLI applies to a new owner ID.
    static func isValidID(_ id: String) -> Bool {
        id.wholeMatch(of: #/[\p{L}\p{Nd}][\p{L}\p{Nd}._\-]{0,63}/#) != nil
    }

    static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name.unicodeScalars.count <= 64
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// "Alex Morgan" becomes "alex".
    static func suggestedID(for name: String) -> String {
        let first = name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        let id = String(first.lowercased().filter { isValidID(String($0)) || "._-".contains($0) }.prefix(64))
        return isValidID(id) ? id : ""
    }

    /// The owner most projects on this Mac already have, or the Mac user's name.
    static func suggestion(from projects: [DiscoveredProject], fullName: String = NSFullUserName()) -> OwnerProfile {
        let owners = projects.compactMap(\.owner).filter { !$0.isEmpty }
        let counts = Dictionary(grouping: owners) { $0 }.mapValues(\.count)
        let name = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let owner = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key {
            return OwnerProfile(id: owner, display_name: name.isEmpty ? owner : name)
        }
        return OwnerProfile(id: suggestedID(for: name), display_name: name)
    }
}

enum OwnerProfileState: Equatable {
    case loading
    /// This command-line tool predates owner profiles.
    case unsupported
    case ready(OwnerProfile?)

    var profile: OwnerProfile? {
        if case .ready(let profile) = self { profile } else { nil }
    }
}

extension OutBuildSystemClient {
    private struct DefaultOwner: Decodable, Sendable { let default_owner: OwnerProfile? }

    static func fetchOwnerProfile(executable: URL = OutBuildClient.installedCLI) async -> OwnerProfileState {
        guard let raw = try? await runRaw(
            executable: executable, arguments: ["--json", "--non-interactive", "profile", "owner", "show"], timeout: 15
        ), let result: DefaultOwner = try? OutBuildClient.decode(raw).value else { return .unsupported }
        return .ready(result.default_owner)
    }

    static func saveOwnerProfile(_ profile: OwnerProfile, executable: URL = OutBuildClient.installedCLI) async throws {
        let raw = try await runRaw(executable: executable, arguments: [
            "--json", "--non-interactive", "profile", "owner", "set", "--id=\(profile.id)", "--display-name=\(profile.name)"
        ], timeout: 15)
        let _: DefaultOwner = try OutBuildClient.decode(raw).value
    }

    static func clearOwnerProfile(executable: URL = OutBuildClient.installedCLI) async throws {
        let raw = try await runRaw(
            executable: executable, arguments: ["--json", "--non-interactive", "profile", "owner", "clear"], timeout: 15
        )
        let _: DefaultOwner = try OutBuildClient.decode(raw).value
    }
}

/// Name and ID fields. The ID follows the name until the person edits it.
struct OwnerProfileFields: View {
    @Binding var name: String
    @Binding var id: String
    @State private var idFollowsName: Bool

    init(name: Binding<String>, id: Binding<String>) {
        _name = name
        _id = id
        _idFollowsName = State(initialValue: id.wrappedValue.isEmpty
            || id.wrappedValue == OwnerProfile.suggestedID(for: name.wrappedValue))
    }

    var body: some View {
        TextField("Your name", text: $name, prompt: Text("Alex Morgan"))
            .onChange(of: name) {
                if idFollowsName { id = OwnerProfile.suggestedID(for: name) }
            }
        TextField("Owner ID", text: Binding(
            get: { id },
            set: { if $0 != id { id = $0; idFollowsName = $0.isEmpty } }
        ), prompt: Text("alex"))
        if !id.isEmpty && !OwnerProfile.isValidID(id) {
            Label("Start with a letter or digit. Use only letters, digits, dots, dashes and underscores.",
                  systemImage: "exclamationmark.circle")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// The Owner tab in the app's Settings.
struct OwnerSettingsForm: View {
    @ObservedObject var workspace: Workspace
    @State private var name = ""
    @State private var id = ""
    @State private var filled: OwnerProfile?
    @State private var problem: String?
    @State private var saving = false

    private var saved: OwnerProfile? { workspace.ownerProfile.profile }
    private var draft: OwnerProfile {
        OwnerProfile(id: id.trimmingCharacters(in: .whitespaces), display_name: name.trimmingCharacters(in: .whitespaces))
    }
    private var canSave: Bool {
        !saving && OwnerProfile.isValidID(draft.id) && OwnerProfile.isValidName(draft.name) && draft != saved
    }

    var body: some View {
        Form {
            Section("Owner profile") {
                // New fields for each fill, which must not count as typing a name.
                OwnerProfileFields(name: $name, id: $id).id(filled)
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(OutBuildTheme.halted)
                }
                HStack {
                    if saved != nil {
                        Button("Remove") { run { try await workspace.clearOwnerProfile() } }.disabled(saving)
                    }
                    Spacer()
                    Button("Save") { run { try await workspace.saveOwnerProfile(draft) } }
                        .outbuildGlassButton(prominent: true, tint: OutBuildTheme.actionTint)
                        .disabled(!canSave)
                }
            }
            Section("How it is used") {
                Label("New projects use this owner. You can still choose another one when you add a project.",
                      systemImage: "folder.badge.plus")
                Label("Projects you already have keep their owner. An owner can't be changed after a project is created.",
                      systemImage: "lock")
                Label("This is only a name. Every project keeps its own signing keys and its own passphrase.",
                      systemImage: "key")
            }
            .foregroundStyle(.secondary)
        }
        .formStyle(.grouped).outbuildScrollEdge()
        .onChange(of: workspace.ownerProfile, initial: true) { fill() }
    }

    private func fill() {
        guard workspace.ownerProfile != .loading else { return }
        let profile = saved ?? workspace.suggestedOwner
        name = profile.name
        id = profile.id
        filled = profile
    }

    private func run(_ work: @escaping () async throws -> Void) {
        saving = true
        problem = nil
        Task {
            do { try await work() } catch { problem = error.localizedDescription }
            saving = false
        }
    }
}
