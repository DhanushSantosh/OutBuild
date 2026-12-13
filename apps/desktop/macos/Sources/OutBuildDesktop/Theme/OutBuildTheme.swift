import AppKit
import SwiftUI

/// Native macOS 26/27 Liquid Glass + Machined Graphite semantic palette.
/// Content layer uses native AppKit semantic surfaces; Liquid Glass is reserved
/// strictly for floating system chrome (sidebar, toolbar, inspector, sheets, Cmd-K).
enum OutBuildTheme {
    // MARK: - Brand & Semantic Status Accents (Used Sparingly)

    static let actionTint = Color(red: 0.02, green: 0.36, blue: 0.64)

    static let signal = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.220, green: 0.741, blue: 0.973, alpha: 1.0),  // #38BDF8
        light: NSColor(srgbRed: 0.008, green: 0.518, blue: 0.780, alpha: 1.0)  // #0284C7
    ))

    static let verified = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.204, green: 0.827, blue: 0.600, alpha: 1.0),  // #34D399
        light: NSColor(srgbRed: 0.020, green: 0.588, blue: 0.412, alpha: 1.0)  // #059669
    ))

    static let caution = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.984, green: 0.749, blue: 0.141, alpha: 1.0),  // #FBBF24
        light: NSColor(srgbRed: 0.851, green: 0.467, blue: 0.024, alpha: 1.0)  // #D97706
    ))

    static let halted = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.973, green: 0.443, blue: 0.443, alpha: 1.0),  // #F87171
        light: NSColor(srgbRed: 0.863, green: 0.149, blue: 0.149, alpha: 1.0)  // #DC2626
    ))

    static let auroraIndigo = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.506, green: 0.549, blue: 0.973, alpha: 1.0),
        light: NSColor(srgbRed: 0.310, green: 0.275, blue: 0.898, alpha: 1.0)
    ))

    // MARK: - Native System Content Surfaces (Zero Fighting with Liquid Glass Chrome)

    static let windowCanvas = Color(nsColor: .windowBackgroundColor)
    static let editorialCanvas = Color(nsColor: .textBackgroundColor)
    static let subtleFill = Color.primary.opacity(0.05)
    static let selectionFill = Color.primary.opacity(0.085)
    static let hairline = Color(nsColor: .separatorColor).opacity(0.55)
    static let hairlineStrong = Color(nsColor: .separatorColor)

    static func statusColor(_ status: String) -> Color {
        switch status.uppercased() {
        case "VERIFIED", "ACTIVE", "ONLINE", "COMPLETED", "ACCEPTED", "APPROVED", "RESOLVED", "HEALTHY", "SENT", "DELIVERED":
            return verified
        case "IN_PROGRESS", "RUNNING", "CLAIMED", "IN_REVIEW", "REVIEW", "OFFERED", "LOCAL", "ACTION", "DECISION":
            return signal
        case "PENDING", "OPEN", "QUEUED", "DEFERRED", "DRAINING", "WAITING", "CONTRACT", "HIGH":
            return caution
        case "BLOCKED", "HALTED", "FAILED", "REJECTED", "REVOKED", "SUSPENDED", "EXPIRED", "CANCELLED", "OFFLINE", "URGENT", "BLOCKER", "RETIRED":
            return halted
        default:
            return .secondary
        }
    }

    static func statusSymbol(_ status: String) -> String {
        switch status.uppercased() {
        case "COMPLETED", "ACCEPTED", "APPROVED", "RESOLVED", "VERIFIED", "DELIVERED":
            return "checkmark.circle.fill"
        case "IN_PROGRESS", "RUNNING":
            return "circle.lefthalf.filled"
        case "IN_REVIEW", "REVIEW":
            return "circle.inset.filled"
        case "CLAIMED", "OFFERED":
            return "circle.dashed.inset.filled"
        case "BLOCKED", "HALTED", "FAILED", "REJECTED", "REVOKED":
            return "exclamationmark.circle.fill"
        case "CANCELLED", "EXPIRED", "RETIRED", "SUSPENDED":
            return "minus.circle"
        case "ONLINE", "ACTIVE", "HEALTHY":
            return "circle.fill"
        case "DRAINING", "DEFERRED", "WAITING":
            return "clock.fill"
        default:
            return "circle"
        }
    }

    enum AppearancePreference: String, CaseIterable, Identifiable {
        case system = "system"
        case dark = "dark"
        case light = "light"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .system: return "System"
            case .dark: return "Dark"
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

// MARK: - Progressive macOS 26/27 Liquid Glass Modifiers

struct OutBuildScrollEdgeModifier: ViewModifier {
    let edges: Edge.Set

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: edges)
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

struct OutBuildFloatingGlassPanelModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            content
                .background {
                    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    if reduceTransparency {
                        shape.fill(OutBuildTheme.windowCanvas)
                    } else {
                        shape.fill(.regularMaterial)
                    }
                }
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

struct OutBuildFloatingGlassCapsuleModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content
                .background {
                    if reduceTransparency {
                        Capsule().fill(OutBuildTheme.windowCanvas)
                    } else {
                        Capsule().fill(.regularMaterial)
                    }
                }
                .overlay(Capsule().strokeBorder(OutBuildTheme.hairline, lineWidth: 0.75))
        }
    }
}

struct OutBuildGlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

// MARK: - Quiet Flat Content-Layer Filter Tabs (Linear / Things 3 Standard — Zero Liquid Glass in Content)

struct QuietFilterTabs<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var count: ((Option) -> Int?)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            tabs.fixedSize(horizontal: true, vertical: false)
            Picker("Filter", selection: $selection) {
                ForEach(options) { Text(label($0)).tag($0) }
            }.labelsHidden().pickerStyle(.menu)
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(options) { option in
                let active = option == selection
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(label(option))
                            .font(.system(size: 12, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .primary : .secondary)
                        if let n = count?(option), n > 0 {
                            Text("\(n)")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(active ? .secondary : .tertiary)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        active ? OutBuildTheme.signal.opacity(0.14) : Color.clear,
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }
}

/// Crisp 13pt Linear-style status glyph (replaces noisy boxed status pills).
struct StatusGlyph: View {
    let status: String
    var size: CGFloat = 13

    var body: some View {
        Image(systemName: OutBuildTheme.statusSymbol(status))
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(OutBuildTheme.statusColor(status))
            .accessibilityLabel(status.replacingOccurrences(of: "_", with: " ").capitalized)
    }
}

extension View {
    func outbuildScrollEdge(_ edges: Edge.Set = .top) -> some View {
        modifier(OutBuildScrollEdgeModifier(edges: edges))
    }

    func outbuildGlassButton(prominent: Bool = false, tint: Color = OutBuildTheme.signal) -> some View {
        modifier(OutBuildGlassButtonModifier(prominent: prominent, tint: tint))
    }

    func outbuildFloatingGlassPanel(cornerRadius: CGFloat = 20) -> some View {
        modifier(OutBuildFloatingGlassPanelModifier(cornerRadius: cornerRadius))
    }

    func outbuildFloatingGlassCapsule() -> some View {
        modifier(OutBuildFloatingGlassCapsuleModifier())
    }
}
