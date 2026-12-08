import SwiftUI

/// Canonical 32x32 "Outward Frame" OutBuild brand mark with Signal Aurora gradient.
/// Supports a serene 14-second ambient color shift that automatically freezes when Reduce Motion is enabled.
struct OutwardFrameMark: View {
    var size: CGFloat = 28
    var animated: Bool = true
    var showTile: Bool = true

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if animated && !reduceMotion {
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
            if showTile {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(dark ? Color(red: 0.075, green: 0.075, blue: 0.090) : Color.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                            .strokeBorder(OutBuildTheme.hairlineStrong, lineWidth: 1)
                    )
            }

            Canvas { ctx, canvasSize in
                let scale = min(canvasSize.width, canvasSize.height) / 32.0
                var frame = OutwardFramePaths.enclosurePath()
                frame = frame.applying(CGAffineTransform(scaleX: scale, y: scale))

                var quadrant = OutwardFramePaths.quadrantPath()
                quadrant = quadrant.applying(CGAffineTransform(scaleX: scale, y: scale))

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
}

private enum OutwardFramePaths {
    static func enclosurePath() -> Path {
        var p = Path()
        // Outer machined O (270° continuous rounded-square frame: x 6..23, y 9..26, outer r 4.5, inner r 1.2)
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
        // Detached upper-right cantilevered quadrant: x 18.5..26, y 6..13.5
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

/// Reusable semantic status pill with icon + label (color-independent accessibility).
struct StatusPill: View {
    let label: String
    let icon: String
    let tint: Color

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(label)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(contrast == .increased ? 0.22 : 0.13), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(tint.opacity(contrast == .increased ? 0.65 : 0.28), lineWidth: 1)
        )
    }

    static func forStatus(_ status: String) -> StatusPill {
        switch status.uppercased() {
        case "ACTIVE", "VERIFIED", "COMPLETED", "APPROVED", "ACCEPTED", "LOCAL":
            return StatusPill(label: status, icon: "checkmark.circle.fill", tint: OutBuildTheme.verified)
        case "IN_PROGRESS", "RUNNING", "CLAIMED", "DELIVERED":
            return StatusPill(label: status, icon: "bolt.circle.fill", tint: OutBuildTheme.signal)
        case "PENDING", "REVIEW", "OFFERED", "OPEN", "AWAITING":
            return StatusPill(label: status, icon: "clock.fill", tint: OutBuildTheme.caution)
        case "BLOCKED", "REJECTED", "CANCELLED", "REVOKED", "SUSPENDED", "OFFLINE":
            return StatusPill(label: status, icon: "exclamationmark.triangle.fill", tint: OutBuildTheme.halted)
        default:
            return StatusPill(label: status, icon: "circle.fill", tint: .secondary)
        }
    }
}

/// Monospace identifier/hash row with one-click copy action.
struct MonospaceCopyRow: View {
    let title: String
    let value: String
    let onCopy: (String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Text(value)
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    onCopy(value, title)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Copy \(title)")
                .accessibilityLabel("Copy \(title)")
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(OutBuildTheme.base, in: RoundedRectangle(cornerRadius: OutBuildTheme.instrumentRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: OutBuildTheme.instrumentRadius, style: .continuous)
                    .strokeBorder(OutBuildTheme.hairline, lineWidth: 1)
            )
        }
    }
}
