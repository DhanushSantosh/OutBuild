import AppKit
import SwiftUI

/// Canonical 32x32 "Outward Frame" OutBuild brand mark.
/// Supports Signal Aurora color and cached monochrome template NSImages for macOS MenuBarExtra.
struct OutwardFrameMark: View {
    var size: CGFloat = 24
    var showTile: Bool = true
    var monochrome: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let stops = dark ? darkGradient : lightGradient

        ZStack {
            if showTile && !monochrome {
                RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                    .fill(dark ? Color(red: 0.09, green: 0.09, blue: 0.105) : Color.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                            .strokeBorder(OutBuildTheme.hairline, lineWidth: 0.75)
                    )
            }

            Canvas { ctx, canvasSize in
                let scale = min(canvasSize.width, canvasSize.height) / 32.0
                let frame = OutwardFramePaths.enclosurePath()
                    .applying(CGAffineTransform(scaleX: scale, y: scale))
                let quadrant = OutwardFramePaths.quadrantPath()
                    .applying(CGAffineTransform(scaleX: scale, y: scale))

                if monochrome {
                    ctx.fill(frame, with: .color(.primary))
                    ctx.fill(quadrant, with: .color(.primary))
                } else {
                    let ink = dark
                        ? Color(red: 0.957, green: 0.957, blue: 0.961)
                        : Color(red: 0.045, green: 0.045, blue: 0.055)
                    ctx.fill(frame, with: .color(ink))
                    ctx.fill(
                        quadrant,
                        with: .linearGradient(
                            Gradient(colors: stops),
                            startPoint: CGPoint(x: 18 * scale, y: 6 * scale),
                            endPoint: CGPoint(x: 26 * scale, y: 14 * scale)
                        )
                    )
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var darkGradient: [Color] {
        [
            Color(red: 0.220, green: 0.741, blue: 0.973),
            Color(red: 0.388, green: 0.400, blue: 0.945),
            Color(red: 0.204, green: 0.827, blue: 0.600)
        ]
    }

    private var lightGradient: [Color] {
        [
            Color(red: 0.008, green: 0.518, blue: 0.780),
            Color(red: 0.310, green: 0.275, blue: 0.898),
            Color(red: 0.020, green: 0.588, blue: 0.412)
        ]
    }

    /// Cached macOS template NSImages for MenuBarExtra.
    /// Stable singletons avoid SwiftUI MenuBarExtraHost re-setting NSStatusBarButton images.
    @MainActor private static let cachedPlainMenuBarImage: NSImage = renderMenuBarTemplateImage(badgeDot: false)
    @MainActor private static let cachedBadgeMenuBarImage: NSImage = renderMenuBarTemplateImage(badgeDot: true)

    @MainActor
    static func menuBarTemplateImage(badgeDot: Bool) -> NSImage {
        badgeDot ? cachedBadgeMenuBarImage : cachedPlainMenuBarImage
    }

    @MainActor
    private static func renderMenuBarTemplateImage(badgeDot: Bool) -> NSImage {
        let size = NSSize(width: badgeDot ? 23 : 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            let glyphSize: CGFloat = 14.5
            let scale = glyphSize / 20.0
            let originOffset = (18.0 - glyphSize) / 2.0
            var transform = AffineTransform.identity
            transform.translate(x: originOffset - 6.0 * scale, y: originOffset - 6.0 * scale)
            transform.scale(scale)

            NSColor.labelColor.setFill()
            let framePath = NSBezierPath(cgPath: OutwardFramePaths.enclosurePath().cgPath)
            framePath.transform(using: transform)
            framePath.fill()

            let quadrantPath = NSBezierPath(cgPath: OutwardFramePaths.quadrantPath().cgPath)
            quadrantPath.transform(using: transform)
            quadrantPath.fill()

            if badgeDot {
                let dotRect = NSRect(x: 18.0, y: 2.5, width: 4.25, height: 4.25)
                NSBezierPath(ovalIn: dotRect).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

private enum OutwardFramePaths {
    static func enclosurePath() -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 15.5, y: 9))
        p.addLine(to: CGPoint(x: 10.5, y: 9))
        p.addArc(center: CGPoint(x: 10.5, y: 13.5), radius: 4.5, startAngle: .degrees(-90), endAngle: .degrees(180), clockwise: true)
        p.addLine(to: CGPoint(x: 6, y: 21.5))
        p.addArc(center: CGPoint(x: 10.5, y: 21.5), radius: 4.5, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        p.addLine(to: CGPoint(x: 18.5, y: 26))
        p.addArc(center: CGPoint(x: 18.5, y: 21.5), radius: 4.5, startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
        p.addLine(to: CGPoint(x: 23, y: 16.5))
        p.addLine(to: CGPoint(x: 19, y: 16.5))
        p.addLine(to: CGPoint(x: 19, y: 20.8))
        p.addArc(center: CGPoint(x: 17.8, y: 20.8), radius: 1.2, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: 11.2, y: 22))
        p.addArc(center: CGPoint(x: 11.2, y: 20.8), radius: 1.2, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: 10, y: 14.2))
        p.addArc(center: CGPoint(x: 11.2, y: 14.2), radius: 1.2, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.addLine(to: CGPoint(x: 15.5, y: 13))
        p.closeSubpath()
        return p
    }

    static func quadrantPath() -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 18.5, y: 6))
        p.addLine(to: CGPoint(x: 21.5, y: 6))
        p.addArc(center: CGPoint(x: 21.5, y: 10.5), radius: 4.5, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: 26, y: 13.5))
        p.addLine(to: CGPoint(x: 22, y: 13.5))
        p.addLine(to: CGPoint(x: 22, y: 11.2))
        p.addArc(center: CGPoint(x: 20.8, y: 11.2), radius: 1.2, startAngle: .degrees(0), endAngle: .degrees(-90), clockwise: true)
        p.addLine(to: CGPoint(x: 18.5, y: 10))
        p.closeSubpath()
        return p
    }
}

/// Clean macOS Inspector key-value row (used exclusively inside `.inspector` and compact tables).
struct InspectorRow: View {
    let label: String
    let value: String
    var monospaced: Bool = false
    var onCopy: ((String, String) -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)

            Text(value)
                .font(monospaced ? .system(size: 11.5, design: .monospaced) : .system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let onCopy {
                Button {
                    onCopy(value, label)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Copy \(label)")
            }
        }
        .padding(.vertical, 2.5)
    }
}

/// Quiet Title-Case group heading matching Things 3 and Linear rhythm.
struct GroupHeaderRow: View {
    let title: String
    let count: Int
    var symbol: String? = nil
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 7) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.88))
            Text("\(count)")
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 5)
    }
}

/// Home and the rail each reserve a landing point for the same persistent mark.
// Both slots can exist during the crossfade. Always target the incoming one.
struct BrandAnchor: PreferenceKey {
    static var defaultValue: [BrandSlot: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [BrandSlot: Anchor<CGRect>], nextValue: () -> [BrandSlot: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

enum BrandSlot: View, Hashable {
    case home, rail

    var body: some View {
        let size: CGFloat = self == .home ? 44 : 28
        Color.clear.frame(width: size, height: size)
            .anchorPreference(key: BrandAnchor.self, value: .bounds) { [self: $0] }
    }
}

struct TravelingBrand: ViewModifier {
    let home: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        content.overlayPreferenceValue(BrandAnchor.self) { anchors in
            GeometryReader { proxy in
                if let anchor = anchors[home ? .home : .rail] {
                    let slot = proxy[anchor]
                    ZStack {
                        RoundedRectangle(cornerRadius: 44 * 0.23, style: .continuous)
                            .fill(dark ? Color(red: 0.09, green: 0.09, blue: 0.105) : Color.white)
                            .overlay(
                                RoundedRectangle(cornerRadius: 44 * 0.23, style: .continuous)
                                    .strokeBorder(OutBuildTheme.hairline, lineWidth: 0.75)
                            )
                            .opacity(home ? 1 : 0)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: home)

                        OutwardFrameMark(size: 44, showTile: false)
                    }
                    .frame(width: 44, height: 44)
                    .scaleEffect(slot.width / 44)
                    .animation(reduceMotion ? nil : .spring(duration: 0.44, bounce: 0.18), value: home)
                    .position(x: slot.midX, y: slot.midY)
                    .animation(reduceMotion ? nil : .spring(duration: 0.44, bounce: 0.14), value: home)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
