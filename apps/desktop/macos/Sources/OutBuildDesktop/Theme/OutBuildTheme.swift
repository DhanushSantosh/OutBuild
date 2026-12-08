import AppKit
import SwiftUI

/// OutBuild Native macOS Design System — Machined Graphite v3.1 · Signal Aurora · macOS 26/27 Liquid Glass
/// Golden rule: Native Liquid Glass owns navigation chrome, floating controls & overlays;
/// content panes stay calm, minimal, and effortlessly legible with whisper-thin hairlines.
enum OutBuildTheme {
    // MARK: - Calm Adaptive Reading Surfaces (Never painted over sidebar or toolbar)

    static let readingCanvas = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.043, green: 0.043, blue: 0.052, alpha: 1.0),   // #0B0B0D
        light: NSColor.textBackgroundColor
    ))

    static let listCanvas = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.055, green: 0.055, blue: 0.067, alpha: 1.0),   // #0E0E11
        light: NSColor.controlBackgroundColor
    ))

    static let subtleFill = Color(nsColor: dynamicColor(
        dark: NSColor(white: 1.0, alpha: 0.045),
        light: NSColor(white: 0.0, alpha: 0.035)
    ))

    static let selectionFill = Color(nsColor: dynamicColor(
        dark: NSColor(white: 1.0, alpha: 0.085),
        light: NSColor(srgbRed: 0.008, green: 0.518, blue: 0.780, alpha: 0.11)
    ))

    static let hairline = Color(nsColor: dynamicColor(
        dark: NSColor(white: 1.0, alpha: 0.075),
        light: NSColor(white: 0.0, alpha: 0.08)
    ))

    static let hairlineStrong = Color(nsColor: dynamicColor(
        dark: NSColor(white: 1.0, alpha: 0.16),
        light: NSColor(white: 0.0, alpha: 0.16)
    ))

    // MARK: - Signal Aurora Semantic Accents

    static let signal = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.220, green: 0.741, blue: 0.973, alpha: 1.0),   // #38BDF8
        light: NSColor(srgbRed: 0.008, green: 0.518, blue: 0.780, alpha: 1.0)   // #0284C7
    ))

    static let auroraIndigo = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.388, green: 0.400, blue: 0.945, alpha: 1.0),   // #6366F1
        light: NSColor(srgbRed: 0.310, green: 0.275, blue: 0.898, alpha: 1.0)   // #4F46E5
    ))

    static let verified = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.204, green: 0.827, blue: 0.600, alpha: 1.0),   // #34D399
        light: NSColor(srgbRed: 0.016, green: 0.471, blue: 0.341, alpha: 1.0)   // #047857
    ))

    static let caution = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.961, green: 0.620, blue: 0.043, alpha: 1.0),   // #F59E0B
        light: NSColor(srgbRed: 0.706, green: 0.325, blue: 0.035, alpha: 1.0)   // #B45309
    ))

    static let halted = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.937, green: 0.267, blue: 0.267, alpha: 1.0),   // #EF4444
        light: NSColor(srgbRed: 0.745, green: 0.071, blue: 0.235, alpha: 1.0)   // #BE123C
    ))

    static let auroraGradient = LinearGradient(
        colors: [signal, auroraIndigo, verified],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func statusColor(_ status: String) -> Color {
        switch status.uppercased() {
        case "ACTIVE", "VERIFIED", "COMPLETED", "APPROVED", "ACCEPTED", "LOCAL":
            return verified
        case "IN_PROGRESS", "RUNNING", "CLAIMED", "DELIVERED", "ACTION", "DECISION":
            return signal
        case "PENDING", "REVIEW", "OFFERED", "OPEN", "AWAITING", "HUMAN":
            return caution
        case "BLOCKED", "REJECTED", "CANCELLED", "REVOKED", "SUSPENDED", "OFFLINE":
            return halted
        default:
            return .secondary
        }
    }

    static func statusIcon(_ status: String) -> String {
        switch status.uppercased() {
        case "IN_PROGRESS": return "circle.lefthalf.filled"
        case "REVIEW": return "eye.circle"
        case "COMPLETED", "APPROVED", "ACCEPTED", "VERIFIED": return "checkmark.circle.fill"
        case "PENDING", "OFFERED": return "clock"
        case "BLOCKED", "REJECTED", "CANCELLED": return "exclamationmark.circle.fill"
        case "OPEN": return "circle.dashed"
        default: return "circle"
        }
    }

    // MARK: - Appearance Preference (Default: System for native Liquid Glass adaptation)

    enum AppearancePreference: String, CaseIterable, Identifiable {
        case system = "system"
        case dark = "dark"
        case light = "light"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .system: return "System (Recommended)"
            case .dark: return "Dark (Machined Graphite)"
            case .light: return "Light"
            }
        }

        var colorScheme: ColorScheme? {
            switch self {
            case .system: return nil
            case .dark: return .dark
            case .light: return .light
            }
        }
    }

    private static func dynamicColor(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.darkAqua, .aqua]) {
            case .darkAqua: return dark
            default: return light
            }
        }
    }
}

// MARK: - macOS 26/27 Liquid Glass Progressive SDK Extensions

struct OutBuildScrollEdgeModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

struct OutBuildMinimizedSearchModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .searchToolbarBehavior(.automatic)
                .searchPresentationToolbarBehavior(.avoidHidingContent)
        } else {
            content
                .searchPresentationToolbarBehavior(.avoidHidingContent)
        }
    }
}

struct OutBuildBackgroundExtensionModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.backgroundExtensionEffect()
        } else {
            content
        }
    }
}

struct OutBuildGlassButtonModifier: ViewModifier {
    let prominent: Bool
    let tint: Color

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                content
                    .buttonStyle(.glassProminent)
                    .tint(tint)
            } else {
                content
                    .buttonStyle(.glass)
            }
        } else {
            if prominent {
                content
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
            } else {
                content
                    .buttonStyle(.bordered)
            }
        }
    }
}

struct OutBuildGlassPanelModifier: ViewModifier {
    let cornerRadius: CGFloat
    let interactive: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: .rect(cornerRadius: cornerRadius)
                )
        } else {
            content
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            contrast == .increased ? OutBuildTheme.hairlineStrong : OutBuildTheme.hairline,
                            lineWidth: 1
                        )
                )
        }
    }
}

struct OutBuildGlassCapsuleModifier: ViewModifier {
    let interactive: Bool
    let tint: Color?
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            let base = tint.map { Glass.regular.tint($0) } ?? Glass.regular
            content
                .glassEffect(interactive ? base.interactive() : base, in: .capsule)
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(
                            contrast == .increased ? OutBuildTheme.hairlineStrong : OutBuildTheme.hairline,
                            lineWidth: 1
                        )
                )
        }
    }
}

/// Fluid morphing Liquid Glass filter capsule strip using GlassEffectContainer + glassEffectID on macOS 26+.
struct GlassFilterBar<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var count: ((Option) -> Int?)? = nil

    @Namespace private var glassNS

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(options) { option in
                        let selected = option == selection
                        Button {
                            withAnimation(.snappy(duration: 0.22)) {
                                selection = option
                            }
                        } label: {
                            pillLabel(option, selected: selected)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(
                            selected ? .regular.tint(OutBuildTheme.signal.opacity(0.28)).interactive() : .identity.interactive(),
                            in: .capsule
                        )
                        .glassEffectID(option.id, in: glassNS)
                    }
                }
                .padding(3)
                .glassEffect(.regular, in: .capsule)
            }
        } else {
            HStack(spacing: 2) {
                ForEach(options) { option in
                    let selected = option == selection
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            selection = option
                        }
                    } label: {
                        pillLabel(option, selected: selected)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                selected ? OutBuildTheme.selectionFill : Color.clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(OutBuildTheme.subtleFill, in: Capsule())
            .overlay(Capsule().strokeBorder(OutBuildTheme.hairline, lineWidth: 0.5))
        }
    }

    private func pillLabel(_ option: Option, selected: Bool) -> some View {
        HStack(spacing: 5) {
            Text(label(option))
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? .primary : .secondary)
            if let value = count?(option), value > 0 {
                Text("\(value)")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(selected ? OutBuildTheme.signal : .secondary)
            }
        }
    }
}

/// Subtle Machined Graphite + Signal Aurora ambient refraction band extending behind Liquid Glass chrome.
struct OutBuildAmbientHorizon: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if !reduceTransparency {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [OutBuildTheme.signal.opacity(0.08), OutBuildTheme.auroraIndigo.opacity(0.05), .clear]
                    : [OutBuildTheme.signal.opacity(0.06), OutBuildTheme.auroraIndigo.opacity(0.03), .clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(height: 150)
            .outbuildBackgroundExtension()
            .allowsHitTesting(false)
        }
    }
}

extension View {
    func outbuildScrollEdge() -> some View {
        modifier(OutBuildScrollEdgeModifier())
    }

    func outbuildMinimizedSearch() -> some View {
        modifier(OutBuildMinimizedSearchModifier())
    }

    func outbuildBackgroundExtension() -> some View {
        modifier(OutBuildBackgroundExtensionModifier())
    }

    func outbuildGlassButton(prominent: Bool = false, tint: Color = OutBuildTheme.signal) -> some View {
        modifier(OutBuildGlassButtonModifier(prominent: prominent, tint: tint))
    }

    func outbuildGlassPanel(cornerRadius: CGFloat = 18, interactive: Bool = false) -> some View {
        modifier(OutBuildGlassPanelModifier(cornerRadius: cornerRadius, interactive: interactive))
    }

    func outbuildGlassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(OutBuildGlassCapsuleModifier(interactive: interactive, tint: tint))
    }
}
