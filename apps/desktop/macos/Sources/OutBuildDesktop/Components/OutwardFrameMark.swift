import AppKit
import SwiftUI

/// Canonical 32x32 "Outward Frame" OutBuild brand mark.
/// Supports full Signal Aurora color (with 14s Reduce-Motion-aware shift) and a clean monochrome template for macOS Menu Bar.
struct OutwardFrameMark: View {
    var size: CGFloat = 24
    var animated: Bool = true
    var showTile: Bool = true
    var monochrome: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if animated && !monochrome && !reduceMotion {
            TimelineView(.periodic(from: .now, by: 1.0 / 20.0)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 14.0) / 14.0
                markContent(phase: phase)
            }
        } else {
            markContent(phase: 0)
        }
    }

    private func markContent(phase: Double) -> some View {
        let dark = colorScheme == .dark
        let stops = dark ? darkStops : lightStops
        let gradColors = [
            interpolate(stops: stops, pos: phase * 4.0),
            interpolate(stops: stops, pos: phase * 4.0 + 1.0),
            interpolate(stops: stops, pos: phase * 4.0 + 2.0)
        ]

        return ZStack {
            if showTile && !monochrome {
                RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                    .fill(dark ? Color(red: 0.075, green: 0.075, blue: 0.090) : Color.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                            .strokeBorder(OutBuildTheme.hairlineStrong, lineWidth: 0.75)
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
                        : Color(red: 0.035, green: 0.035, blue: 0.043)
                    ctx.fill(frame, with: .color(ink))
                    ctx.fill(
                        quadrant,
                        with: .linearGradient(
                            Gradient(colors: gradColors),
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

    private var darkStops: [(Double, Double, Double)] {
        [
            (0.220, 0.741, 0.973), // #38BDF8
            (0.388, 0.400, 0.945), // #6366F1
            (0.204, 0.827, 0.600), // #34D399
            (0.133, 0.827, 0.933)  // #22D3EE
        ]
    }

    private var lightStops: [(Double, Double, Double)] {
        [
            (0.008, 0.518, 0.780), // #0284C7
            (0.310, 0.275, 0.898), // #4F46E5
            (0.020, 0.588, 0.412), // #059669
            (0.031, 0.569, 0.698)  // #0891B2
        ]
    }

    private func interpolate(stops: [(Double, Double, Double)], pos: Double) -> Color {
        let count = stops.count
        let wrapped = pos.truncatingRemainder(dividingBy: Double(count))
        let positive = wrapped < 0 ? wrapped + Double(count) : wrapped
        let idx = Int(floor(positive))
        let frac = positive - Double(idx)
        let a = stops[idx % count]
        let b = stops[(idx + 1) % count]
        return Color(
            red: a.0 + (b.0 - a.0) * frac,
            green: a.1 + (b.1 - a.1) * frac,
            blue: a.2 + (b.2 - a.2) * frac
        )
    }

    /// Cached macOS template NSImages for MenuBarExtra.
    /// Returning stable singleton instances prevents SwiftUI's MenuBarExtraHost from re-calling
    /// NSStatusBarButton.setImage on every graph update.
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

/// Restrained Linear/Things-style status indicator: crisp 6.5pt dot + quiet label.
struct StatusDotLabel: View {
    let status: String
    var showLabel: Bool = true

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(OutBuildTheme.statusColor(status))
                .frame(width: 6.5, height: 6.5)
            if showLabel {
                Text(formattedLabel)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var formattedLabel: String {
        status.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

/// Crisp monospace chip for declared lease resource paths, tags, or key fingerprints.
struct ScopeChip: View {
    let text: String
    var icon: String? = nil
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(tint)
            }
            Text(text)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.86))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(OutBuildTheme.hairline, lineWidth: 0.75)
        )
    }
}

/// Clean key-value metadata row with optional 1-click copy.
struct MetadataFieldRow: View {
    let label: String
    let value: String
    var monospaced: Bool = false
    var onCopy: ((String, String) -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)

            Text(value)
                .font(monospaced ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let onCopy {
                Button {
                    onCopy(value, label)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Copy \(label)")
            }
        }
        .padding(.vertical, 4)
    }
}

/// Horizontal wrapping chip flow for declared resource scopes and tags.
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxWidth, x), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
