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
    let gutter: CGFloat
    init(_ title: String, _ subtitle: String, gutter: CGFloat = OutBuildMetrics.gutter) {
        self.title = title
        self.subtitle = subtitle
        self.gutter = gutter
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, gutter).padding(.top, 20).padding(.bottom, 4)
    }
}

/// Settings sections that fill the page: two equal columns with an optional
/// full-width section below, or a single column when the page is narrow.
struct SettingsColumns<Leading: View, Trailing: View, Footer: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        GeometryReader { geo in
            let layout = geo.size.width >= OutBuildMetrics.twoColumns
                ? AnyLayout(HStackLayout(alignment: .top, spacing: OutBuildMetrics.gutter))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: OutBuildMetrics.gutter))
            ScrollView {
                VStack(alignment: .leading, spacing: OutBuildMetrics.gutter) {
                    layout {
                        column(leading)
                        column(trailing)
                    }
                    footer()
                }
                .padding(OutBuildMetrics.gutter)
            }
            .outbuildScrollEdge()
        }
    }

    private func column(_ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: OutBuildMetrics.gutter) { content() }
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// A titled card of rows. Its edge sits exactly on the page gutter, which the
/// system's grouped form does not allow, and it uses the app's one border.
struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: content()) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Hairline().padding(.leading, 12) }
                        row
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                    }
                }
            }
            .background(OutBuildTheme.subtleFill, in: shape)
            .overlay(shape.strokeBorder(OutBuildTheme.hairline, lineWidth: 1))
        }
        .labeledContentStyle(SettingsRowStyle())
    }
}

private struct SettingsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            configuration.label.fixedSize()
            Spacer(minLength: 0)
            configuration.content.foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
        }
    }
}

/// Where a confirmation may float: centered on the page, above any controls
/// docked to the bottom of it.
struct NoticePlacement {
    var page: Anchor<CGRect>?
    var bottomBar: Anchor<CGRect>?
}

struct NoticePlacementKey: PreferenceKey {
    static let defaultValue = NoticePlacement()

    static func reduce(value: inout NoticePlacement, nextValue: () -> NoticePlacement) {
        let next = nextValue()
        value.page = next.page ?? value.page
        value.bottomBar = next.bottomBar ?? value.bottomBar
    }
}

extension View {
    /// A pane inside a page can claim the area; the innermost claim wins.
    func outbuildNoticeArea(_ area: WritableKeyPath<NoticePlacement, Anchor<CGRect>?>) -> some View {
        transformAnchorPreference(key: NoticePlacementKey.self, value: .bounds) { placement, bounds in
            if placement[keyPath: area] == nil { placement[keyPath: area] = bounds }
        }
    }
}

/// A confirmation that floats over the page, so nothing moves when it appears.
/// It leaves by itself, but waits while the pointer is on it or VoiceOver is on.
struct NoticeOverlay: View {
    let message: String
    let placement: NoticePlacement
    let dismiss: () -> Void

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var hovering = false

    private struct Countdown: Equatable {
        let message: String
        let paused: Bool
    }

    var body: some View {
        GeometryReader { geo in
            let page = placement.page.map { geo[$0] } ?? CGRect(origin: .zero, size: geo.size)
            let bar = placement.bottomBar.map { geo[$0] }
            capsule
                .padding(.horizontal, OutBuildMetrics.gutter)
                .frame(width: page.width, height: max(0, (bar?.minY ?? page.maxY) - 12), alignment: .bottom)
                .offset(x: page.minX)
        }
        .task(id: Countdown(message: message, paused: hovering || voiceOver)) {
            guard !hovering, !voiceOver else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { dismiss() }
        }
    }

    private var capsule: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(OutBuildTheme.verified)
            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(3)
                .help(message)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss Notification")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .outbuildFloatingGlassCapsule()
        .onHover { hovering = $0 }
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

struct SidebarVibrantBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// A single material behind both Home and project navigation. The foreground
/// controls provide the glass, so reading and scrolling never stack glass panes.
struct WorkspaceBackdrop: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if reduceTransparency || contrast == .increased {
                OutBuildTheme.windowCanvas
            } else {
                SidebarVibrantBackground()
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct ProjectMonogramTile: View {
    let monogram: String
    var photo: NSImage? = nil
    let selected: Bool
    let hovered: Bool
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: selected || hovered ? size * 0.32 : size * 0.5, style: .continuous)
        Group {
            if let photo {
                Image(nsImage: photo).resizable().interpolation(.high).scaledToFill()
            } else {
                Text(monogram)
                    .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
                    .foregroundStyle(selected ? OutBuildTheme.signal : .primary)
            }
        }
        .frame(width: size, height: size)
        .background(
            selected || hovered
                ? OutBuildTheme.signal.opacity(selected ? 0.16 : 0.09)
                : Color(nsColor: .controlBackgroundColor),
            in: shape
        )
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                selected ? OutBuildTheme.signal.opacity(photo == nil ? 0.45 : 0.9) : OutBuildTheme.hairline,
                lineWidth: selected && photo != nil ? 2 : 1
            )
        )
    }
}
