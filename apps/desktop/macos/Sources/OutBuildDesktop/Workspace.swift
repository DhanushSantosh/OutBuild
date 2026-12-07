import AppKit
import SwiftUI

@MainActor
final class Workspace: ObservableObject {
    @Published private(set) var project: URL?
    @Published private(set) var status: ProjectStatus?
    @Published private(set) var actions: [String: OpenAction] = [:]
    @Published private(set) var profiles: [LocalProfile] = []
    @Published private(set) var selectedProfile: LocalProfile?
    @Published private(set) var verification: Verification?
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    @Published private(set) var error: String?

    private var client: OutBuildClient? {
        project.map {
            OutBuildClient(executable: OutBuildClient.installedCLI, project: $0, profile: selectedProfile)
        }
    }

    var canAcknowledge: Bool {
        !busy && status?.integrity.verified == true && status?.integrity.connectivity == "LOCAL"
            && selectedProfile?.actor == status?.acting_as.actor && selectedProfile != nil
    }

    func chooseProject() {
        let dialog = NSOpenPanel()
        dialog.title = "Open an OutBuild Project"
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = false
        dialog.allowsMultipleSelection = false
        guard dialog.runModal() == .OK, let selection = dialog.url else { return }
        Task { await open(selection) }
    }

    func open(_ selection: URL) async {
        guard !busy else { return }
        project = selection.standardizedFileURL.resolvingSymlinksInPath()
        status = nil
        actions = [:]
        profiles = []
        selectedProfile = nil
        verification = nil
        notice = nil
        await refresh()
    }

    func selectProfile(_ id: String) async {
        guard !busy else { return }
        selectedProfile = profiles.first { $0.id == id }
        status = nil
        actions = [:]
        verification = nil
        await refresh()
    }

    func refresh() async {
        guard let client, !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            async let state: ProjectStatus = client.request(["status"])
            async let attention: Attention = client.request(["attention"])
            async let known: Profiles = client.request(["profile", "list"])
            let (stateValue, attentionValue, knownValue) = try await (state, attention, known)
            status = stateValue
            actions = attentionValue.open_actions
            profiles = knownValue.profiles.values.filter {
                URL(fileURLWithPath: $0.project_root).standardizedFileURL.resolvingSymlinksInPath().path
                    == client.project.path
            }.sorted { $0.actor < $1.actor }
        } catch {
            self.error = error.localizedDescription
            status = nil
            actions = [:]
        }
    }

    func verify() async {
        guard let client, !busy else { return }
        busy = true
        error = nil
        verification = nil
        defer { busy = false }
        do {
            verification = try await client.request(["verify"])
        } catch {
            self.error = error.localizedDescription
        }
    }

    func acknowledge(_ id: String) async {
        guard canAcknowledge, actions[id]?.status == "PENDING", let client else { return }
        busy = true
        error = nil
        notice = nil
        do {
            let receipt: Receipt = try await client.request(["message", "ack", "--id", id])
            notice = "Acknowledged by \(receipt.actor) at event \(receipt.sequence)."
            busy = false
            await refresh()
        } catch {
            self.error = error.localizedDescription
            busy = false
        }
    }
}
