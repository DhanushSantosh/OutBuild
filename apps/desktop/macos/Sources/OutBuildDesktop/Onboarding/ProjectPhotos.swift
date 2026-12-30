import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Project photos, kept on this Mac only and filed under the project's ID, so
/// a photo follows a moved folder (RFC 0055).
@MainActor
final class ProjectPhotos: ObservableObject {
    static let shared = ProjectPhotos()
    nonisolated static let side = 512

    private let directory: URL
    @Published private var images: [String: NSImage] = [:]
    private var missing: Set<String> = []

    init(directory: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory
            .appendingPathComponent("OutBuild", isDirectory: true)
            .appendingPathComponent("Project Photos", isDirectory: true)
    }

    /// The name is a digest, so an ID can never point outside the folder.
    func file(for projectID: String) -> URL {
        let digest = SHA256.hash(data: Data(projectID.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest).appendingPathExtension("png")
    }

    func image(for projectID: String?) -> NSImage? {
        guard let projectID, !projectID.isEmpty, !missing.contains(projectID) else { return nil }
        if let image = images[projectID] { return image }
        guard let data = try? Data(contentsOf: file(for: projectID)), let image = NSImage(data: data) else {
            missing.insert(projectID)
            return nil
        }
        // Reading happens while a view is drawing, so publish it afterwards.
        Task { if images[projectID] == nil, !missing.contains(projectID) { images[projectID] = image } }
        return image
    }

    /// `png` must come from `prepare`.
    func save(_ png: Data, for projectID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: file(for: projectID), options: .atomic)
        missing.remove(projectID)
        images[projectID] = NSImage(data: png)
    }

    func remove(for projectID: String) {
        try? FileManager.default.removeItem(at: file(for: projectID))
        missing.insert(projectID)
        images[projectID] = nil
    }

    /// Crops to a centred square, scales down to 512 pixels and writes a new
    /// PNG, so nothing but the pixels is kept.
    nonisolated static func prepare(_ data: Data) -> Data? {
        guard let source = cgImage(from: data) else { return nil }
        let short = min(source.width, source.height)
        let side = min(short, Self.side)
        guard side > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let scale = CGFloat(side) / CGFloat(short)
        let size = CGSize(width: CGFloat(source.width) * scale, height: CGFloat(source.height) * scale)
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2,
                                        width: size.width, height: size.height))
        guard let square = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, square, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    private nonisolated static func cgImage(from data: Data) -> CGImage? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Double,
           let height = properties[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 {
            // Large enough that the short side still fills the square.
            let longSide = min(8192, (Double(side) * max(width, height) / min(width, height)).rounded(.up))
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longSide
            ] as CFDictionary)
        }
        // Vector logos, which ImageIO does not read.
        guard let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = CGFloat(side) / min(image.size.width, image.size.height)
        guard scale.isFinite, max(image.size.width, image.size.height) * scale <= 8192 else { return nil }
        var frame = CGRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
        return image.cgImage(forProposedRect: &frame, context: nil, hints: nil)
    }

    /// Reads and converts a file away from the main thread.
    nonisolated static func prepare(contentsOf url: URL) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: url)).flatMap { prepare($0) }
        }.value
    }
}

/// A project's photo, or its letters when it has none.
struct ProjectTile: View {
    let projectID: String?
    let name: String
    var selected = false
    var hovered = false
    let size: CGFloat
    @ObservedObject private var photos = ProjectPhotos.shared

    init(_ project: DiscoveredProject, selected: Bool = false, hovered: Bool = false, size: CGFloat) {
        self.init(projectID: project.projectID, name: project.name, selected: selected, hovered: hovered, size: size)
    }

    init(projectID: String?, name: String, selected: Bool = false, hovered: Bool = false, size: CGFloat) {
        self.projectID = projectID
        self.name = name
        self.selected = selected
        self.hovered = hovered
        self.size = size
    }

    var body: some View {
        ProjectMonogramTile(monogram: DiscoveredProject.makeMonogram(from: name), photo: photos.image(for: projectID),
                            selected: selected, hovered: hovered, size: size)
            .accessibilityHidden(true)
    }
}

/// Choose, drop, change or remove a photo.
struct ProjectPhotoWell: View {
    let name: String
    let photo: NSImage?
    var size: CGFloat = 72
    let onChange: (Data?) -> Void

    @State private var targeted = false
    @State private var problem: String?

    var body: some View {
        HStack(spacing: 16) {
            Button(action: choose) {
                ProjectMonogramTile(monogram: DiscoveredProject.makeMonogram(from: name), photo: photo,
                                    selected: targeted, hovered: true, size: size)
            }
            .buttonStyle(.plain)
            .help("Choose a photo, or drop one here")
            .accessibilityLabel(photo == nil ? "Choose a project photo" : "Change the project photo")
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: \.isFileURL) else { return false }
                use(url)
                return true
            } isTargeted: { targeted = $0 }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Button(photo == nil ? "Choose Photo…" : "Change Photo…", action: choose)
                    if photo != nil {
                        Button("Remove") { problem = nil; onChange(nil) }.accessibilityLabel("Remove the project photo")
                    }
                }
                .controlSize(.small)
                Text(problem ?? "A logo or picture, kept on this Mac.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Photo"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        use(url)
    }

    private func use(_ url: URL) {
        Task {
            if let png = await ProjectPhotos.prepare(contentsOf: url) {
                problem = nil
                onChange(png)
            } else {
                problem = "macOS can't read \(url.lastPathComponent) as an image."
            }
        }
    }
}
