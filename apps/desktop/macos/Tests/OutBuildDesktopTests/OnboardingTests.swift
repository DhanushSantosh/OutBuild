import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import OutBuildDesktop

/// RFC 0055: one owner profile, Add Project, photos, setup and the guide.
final class OnboardingTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ob-onboarding-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func standIn(_ script: String) throws -> URL {
        let cli = folder.appendingPathComponent("cli-\(UUID().uuidString)")
        try "#!/bin/sh\n\(script)\n".write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        return cli
    }

    private func defaults() throws -> UserDefaults {
        let name = "ob-onboarding-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func project(_ name: String, owner: String?) -> DiscoveredProject {
        DiscoveredProject(id: "/p/\(name)", url: URL(fileURLWithPath: "/p/\(name)"), name: name, projectID: name, profiles: [],
                          existsOnDisk: true, hasOutBuildConfig: true, runtimeMode: nil, authorityURL: nil, owner: owner,
                          schemaVersion: nil, isRegistered: true)
    }

    // MARK: Owner profile

    func testOwnerIDsFollowTheCLIRule() {
        for id in ["alex", "Alex", "a.b-c_d", "7", "élan"] { XCTAssertTrue(OwnerProfile.isValidID(id), id) }
        for id in ["", "two words", "a:b", "../up", "-x", "_x", "a\nb", String(repeating: "a", count: 65)] {
            XCTAssertFalse(OwnerProfile.isValidID(id), id)
        }
        XCTAssertEqual(OwnerProfile.suggestedID(for: "Alex Morgan"), "alex")
        XCTAssertEqual(OwnerProfile.suggestedID(for: "O'Neil"), "oneil")
        XCTAssertEqual(OwnerProfile.suggestedID(for: "  "), "")
    }

    func testTheSuggestedOwnerIsTheOneMostProjectsHave() {
        let projects = [project("a", owner: "alex"), project("b", owner: "Alex"), project("c", owner: "alex"), project("d", owner: nil)]
        XCTAssertEqual(OwnerProfile.suggestion(from: projects, fullName: "Alex Morgan"), OwnerProfile(id: "alex", display_name: "Alex Morgan"))
        XCTAssertEqual(OwnerProfile.suggestion(from: [], fullName: "Sam Lee"), OwnerProfile(id: "sam", display_name: "Sam Lee"))
        XCTAssertEqual(OwnerProfile.suggestion(from: [], fullName: ""), OwnerProfile(id: "", display_name: ""))
    }

    func testOwnerProfileStates() async throws {
        let none = try standIn(#"echo '{"api_version":"outbuild/v1","ok":true,"result":{"default_owner":null}}'"#)
        let some = try standIn(#"echo '{"api_version":"outbuild/v1","ok":true,"result":{"default_owner":{"id":"alex","display_name":"Alex Morgan"}}}'"#)
        // A command group without the subcommand prints its help and succeeds.
        let older = try standIn("echo 'Work with local signing profiles'")
        let unset = await OutBuildSystemClient.fetchOwnerProfile(executable: none)
        let set = await OutBuildSystemClient.fetchOwnerProfile(executable: some)
        let old = await OutBuildSystemClient.fetchOwnerProfile(executable: older)
        XCTAssertEqual(unset, .ready(nil))
        XCTAssertEqual(set, .ready(OwnerProfile(id: "alex", display_name: "Alex Morgan")))
        XCTAssertEqual(old, .unsupported)
    }

    func testCreatingAProjectPassesTheOwnerAndServer() async throws {
        let log = folder.appendingPathComponent("arguments")
        let cli = try standIn("printf '%s\\n' \"$@\" > '\(log.path)'")
        try await OutBuildSystemClient.initProject(at: folder, owner: "alex", server: nil, executable: cli)
        var arguments = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertTrue(arguments.contains("--owner=alex"))
        XCTAssertTrue(arguments.contains("personal"))
        XCTAssertFalse(arguments.contains("--authority-url"))
        try await OutBuildSystemClient.initProject(
            at: folder, owner: "alex", server: TeamServer(url: "https://example.com", publicKey: "KEY"), executable: cli)
        arguments = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertTrue(arguments.contains("service"))
        XCTAssertTrue(arguments.contains("https://example.com"))
        XCTAssertTrue(arguments.contains("KEY"))
    }

    // MARK: Folders

    func testFolderOutcomes() throws {
        let home = folder.appendingPathComponent("home", isDirectory: true)
        let code = home.appendingPathComponent("code", isDirectory: true)
        try FileManager.default.createDirectory(at: code, withIntermediateDirectories: true)
        XCTAssertEqual(ProjectFolder.check(code, home: home), .needsSetup)
        func isRefused(_ url: URL) -> Bool { if case .refused = ProjectFolder.check(url, home: home) { true } else { false } }
        XCTAssertTrue(isRefused(home))
        XCTAssertTrue(isRefused(URL(fileURLWithPath: "/")))
        XCTAssertTrue(isRefused(home.appendingPathComponent("gone")))
        let file = home.appendingPathComponent("file")
        try Data().write(to: file)
        XCTAssertTrue(isRefused(file))
        // A link to the home folder is still the home folder.
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: home)
        XCTAssertTrue(isRefused(link))
        XCTAssertThrowsError(try ProjectFolderGate().panel(self, validate: URL(fileURLWithPath: "/")))

        try writeConfig(in: code, id: "ob-code")
        XCTAssertEqual(ProjectFolder.check(code, home: home), .ready)
    }

    private func writeConfig(in folder: URL, id: String) throws {
        let runtime = folder.appendingPathComponent(".outbuild", isDirectory: true)
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
        try Data(#"{"project_id":"\#(id)","owner":"alex"}"#.utf8).write(to: runtime.appendingPathComponent("config.json"))
    }

    @MainActor
    func testAFolderThatIsNotAProjectOffersSetUpAndIsNotRemembered() async throws {
        let workspace = Workspace()
        workspace.addProject(at: folder)
        XCTAssertEqual(workspace.activeSheet, .addProject(folder.standardizedFileURL.resolvingSymlinksInPath()))
        XCTAssertNil(workspace.project)
        XCTAssertNil(workspace.error)
        workspace.activeSheet = nil
        workspace.addProject(at: URL(fileURLWithPath: "/"))
        XCTAssertNil(workspace.activeSheet)
        XCTAssertNotNil(workspace.error)
    }

    // MARK: Photos

    /// A wide picture: red on the left, green in the middle, blue on the right,
    /// with location data that must not survive.
    private func picture(width: Int = 1800, height: Int = 600, type: UTType = .jpeg) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (index, color) in [CGColor(red: 1, green: 0, blue: 0, alpha: 1), CGColor(red: 0, green: 1, blue: 0, alpha: 1),
                               CGColor(red: 0, green: 0, blue: 1, alpha: 1)].enumerated() {
            context.setFillColor(color)
            context.fill(CGRect(x: index * width / 3, y: 0, width: width / 3, height: height))
        }
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, context.makeImage()!, [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "private note"]
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testPhotosBecomeSmallSquaresWithoutMetadata() throws {
        let original = try picture()
        let before = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(original as CFData, nil)!, 0, nil) as? [CFString: Any])
        XCTAssertNotNil(before[kCGImagePropertyGPSDictionary], "The fixture must carry a location")

        let png = try XCTUnwrap(ProjectPhotos.prepare(original))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.png.identifier)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 512)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 512)
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
        XCTAssertNil((properties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifUserComment])

        // The middle third is kept, from edge to edge.
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
        for x in [8, 256, 503] {
            let color = try XCTUnwrap(bitmap.colorAt(x: x, y: 256)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(color.greenComponent, 0.8, "x \(x)")
            XCTAssertLessThan(color.redComponent, 0.3, "x \(x)")
        }
    }

    func testOtherPictureTypes() throws {
        XCTAssertNotNil(ProjectPhotos.prepare(try picture(type: .png)))
        XCTAssertNotNil(ProjectPhotos.prepare(try picture(type: .heic)))
        let small = try XCTUnwrap(ProjectPhotos.prepare(try picture(width: 90, height: 60, type: .png)))
        XCTAssertEqual(NSBitmapImageRep(data: small)?.pixelsWide, 60, "A small picture is not enlarged")
        let logo = Data(##"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><rect width="40" height="20" fill="#00ff00"/></svg>"##.utf8)
        let drawn = try XCTUnwrap(ProjectPhotos.prepare(logo))
        XCTAssertGreaterThan(try XCTUnwrap(NSBitmapImageRep(data: drawn)?.colorAt(x: 5, y: 5)?.usingColorSpace(.sRGB)).greenComponent, 0.8)
        XCTAssertNil(ProjectPhotos.prepare(Data("not a picture".utf8)))
        XCTAssertNil(ProjectPhotos.prepare(Data()))
    }

    @MainActor
    func testPhotosAreFiledByProjectAndDeletedWithIt() throws {
        let store = folder.appendingPathComponent("photos", isDirectory: true)
        let png = try XCTUnwrap(ProjectPhotos.prepare(try picture()))
        let photos = ProjectPhotos(directory: store)
        XCTAssertNil(photos.image(for: "ob-one"))
        try photos.save(png, for: "ob-one")
        XCTAssertNotNil(photos.image(for: "ob-one"), "A photo added after a miss must show")
        XCTAssertNil(photos.image(for: "ob-two"))
        // The folder's path plays no part, so a moved project keeps its photo.
        XCTAssertNotNil(ProjectPhotos(directory: store).image(for: "ob-one"))
        for id in ["../../escape", "/etc/passwd", ""] {
            XCTAssertEqual(photos.file(for: id).deletingLastPathComponent().path, store.path)
        }
        photos.remove(for: "ob-one")
        XCTAssertNil(photos.image(for: "ob-one"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: photos.file(for: "ob-one").path))
    }

    // MARK: Setup

    func testSetupResumesAtEveryStepAndStaysFinished() throws {
        let progress = SetupProgress(defaults: try defaults())
        XCTAssertEqual(progress.step, .welcome)
        for step in SetupStep.allCases {
            progress.save(step)
            XCTAssertEqual(progress.step, step)
        }
        progress.save(nil)
        XCTAssertNil(progress.step)
        XCTAssertEqual(SetupStep.welcome.next, .mac)
        XCTAssertNil(SetupStep.project.next)
        XCTAssertNil(SetupStep.welcome.previous)
        XCTAssertEqual(SetupStep.project.previous, .owner)
    }

    // MARK: Guide

    private func facts(agents: String = "[]", grants: String = "[]", tasks: String = "[]", messages: String = "[]",
                       approvals: String = "[]", checked: Bool = false) throws -> GuideFacts {
        func decode<T: Decodable>(_ json: String) throws -> [T] { try JSONDecoder().decode([T].self, from: Data(json.utf8)) }
        return GuideFacts(owner: "alex", agents: try decode(agents), grants: try decode(grants), tasks: try decode(tasks),
                          messages: try decode(messages), approvals: try decode(approvals), checkedHistory: checked)
    }

    func testEachGuideItemTicksFromProjectState() throws {
        func done(_ facts: GuideFacts) -> [GuideStep] { GuideStep.allCases.filter(facts.isDone) }
        let owner = #"{"id":"alex","display_name":"Alex","status":"ACTIVE","principal_type":"HUMAN"}"#
        XCTAssertEqual(done(try facts(agents: "[\(owner)]")), [])
        XCTAssertEqual(try facts(agents: "[\(owner)]").nextStep, .passphrase)
        XCTAssertEqual(done(try facts(agents: #"[{"id":"alex","display_name":"Alex","status":"ACTIVE","principal_type":"HUMAN","elevated_key_fingerprint":"f"}]"#)), [.passphrase])
        // Another person is not an agent.
        XCTAssertEqual(done(try facts(agents: #"[{"id":"sam","display_name":"Sam","status":"ACTIVE","principal_type":"HUMAN"}]"#)), [])
        XCTAssertEqual(done(try facts(grants: #"[{"agent_id":"codex","role":"REVIEWER","expires_at":"2020-01-01T00:00:00Z","status":"ISSUED"}]"#)), [.invite])
        XCTAssertEqual(done(try facts(agents: #"[{"id":"codex","display_name":"Codex","status":"CANDIDATE","principal_type":"AGENT"}]"#)), [.invite])
        XCTAssertEqual(done(try facts(agents: #"[{"id":"codex","display_name":"Codex","status":"ACTIVE","principal_type":"AGENT"}]"#)), [.invite, .join])
        XCTAssertEqual(done(try facts(tasks: #"[{"id":"t","title":"T","status":"COMPLETED"}]"#)), [.task])

        func message(from: String, status: String) -> String {
            #"[{"id":"m","kind":"ACTION","from":"\#(from)","subject":"S","status":"OPEN","recipients":[{"principal":"alex","status":"\#(status)"}]}]"#
        }
        for status in ["PENDING", "DELIVERED"] { XCTAssertEqual(done(try facts(messages: message(from: "codex", status: status))), [], status) }
        XCTAssertEqual(done(try facts(messages: message(from: "codex", status: "ACCEPTED"))), [.message])
        XCTAssertEqual(done(try facts(messages: message(from: "alex", status: "PENDING"))), [.message])

        func approval(_ status: String) -> String { #"[{"id":"a","tier":"HUMAN","action":"Release","status":"\#(status)"}]"# }
        XCTAssertEqual(done(try facts(approvals: approval("PENDING"))), [])
        XCTAssertEqual(done(try facts(approvals: approval("APPROVED"))), [.approval])
        XCTAssertEqual(done(try facts(approvals: approval("REJECTED"))), [.approval])
        XCTAssertEqual(done(try facts(checked: true)), [.history])
    }

    func testTheGuideRemembersEachProjectByItself() throws {
        let memory = GuideMemory(defaults: try defaults())
        memory.setHidden(true, "one")
        memory.setCheckedHistory("two")
        XCTAssertTrue(memory.isHidden("one"))
        XCTAssertFalse(memory.isHidden("two"))
        XCTAssertTrue(memory.hasCheckedHistory("two"))
        memory.setHidden(false, "one")
        memory.forget("two")
        XCTAssertFalse(memory.isHidden("one"))
        XCTAssertFalse(memory.hasCheckedHistory("two"))
    }

    /// Show Me needs a create button on every page where it may point at one.
    @MainActor
    func testEveryGuideItemHasAControlToPointAt() {
        let workspace = Workspace()
        for step in GuideStep.allCases {
            if workspace.guideSpot(for: step) == .create { XCTAssertNotNil(step.page.action, step.title) }
            XCTAssertFalse(workspace.guideHint(for: step).isEmpty)
        }
    }

    // MARK: Pages

    @MainActor
    func testEveryPageBelongsToOneSidebarEntry() {
        for page in ProjectPage.allCases {
            XCTAssertTrue(ProjectPage.destinations.contains(page.destination))
            XCTAssertEqual(page.destination.section, page.section)
        }
        XCTAssertEqual(ProjectPage.blockers.destination, .tasks)
        XCTAssertEqual(ProjectPage.audit.destination, .settings)
        XCTAssertNil(ProjectPage.activity.action, "Verifying lives in Audit & health")
    }

    @MainActor
    func testVerifyingOpensAuditAndHealth() {
        let workspace = Workspace()
        workspace.jump(to: .verifyHistory)
        XCTAssertEqual(workspace.page, .audit)
    }
}
