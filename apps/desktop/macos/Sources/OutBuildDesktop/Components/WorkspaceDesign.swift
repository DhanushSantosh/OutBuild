import SwiftUI
import AppKit

struct ProviderMark: View {
    let actor: String
    var size: CGFloat = 22
    var human = false

    static func builtIn(_ actor: String) -> String? {
        let value = actor.lowercased()
        return ["claude", "codex", "opencode"].first { value == $0 || value.hasPrefix($0 + "-") }
    }

    private static let artwork: [String: NSImage] = {
        var images = [String: NSImage]()
        for name in ["claude", "codex", "opencode"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Agents"),
               let image = NSImage(contentsOf: url), image.isValid {
                images[name] = image
            }
        }
        return images
    }()

    var body: some View {
        Group {
            if !human, let name = Self.builtIn(actor), let image = Self.artwork[name] {
                Image(nsImage: image)
                    .renderingMode(name == "codex" ? .template : .original)
                    .resizable().scaledToFit().foregroundStyle(.primary)
                    .padding(name == "opencode" ? size * 0.14 : 0)
                    .background {
                        if name == "opencode" { RoundedRectangle(cornerRadius: size * 0.2).fill(.black) }
                    }
            } else {
                Image(systemName: human ? "person.fill" : "person.crop.circle")
                    .foregroundStyle(OutBuildTheme.signal)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct PageHeading: View {
    let title: String
    let subtitle: String
    init(_ title: String, _ subtitle: String) {
        self.title = title
        self.subtitle = subtitle
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 6)
    }
}

struct ReplyKey: Hashable {
    let project: URL
    let actor: String
    let message: String
}

struct PendingReply: Identifiable {
    let id = UUID()
    let key: ReplyKey
    let recipient: String
    let subject: String
    let task: String?
    let body: String
}
