import AppKit
import SwiftUI

/// Native macOS 26/27 Liquid Glass + Machined Graphite semantic palette.
/// Content layer uses native AppKit semantic surfaces; Liquid Glass is reserved
/// strictly for floating system chrome (sidebar, toolbar, inspector, sheets, Cmd-K).
enum OutBuildTheme {
    // MARK: - Brand & Semantic Status Accents (Used Sparingly)

    /// Button fills. White text has to read on these in light and dark, so they
    /// don't lighten in dark mode the way `signal` and `halted` do.
    static let actionTint = Color(red: 0.02, green: 0.36, blue: 0.64)
    static let dangerTint = Color(red: 0.80, green: 0.11, blue: 0.13)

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

    // MARK: - Native System Content Surfaces (Zero Fighting with Liquid Glass Chrome)

    static let windowCanvas = Color(nsColor: .windowBackgroundColor)
    static let editorialCanvas = Color(nsColor: .textBackgroundColor)
    static let subtleFill = Color.primary.opacity(0.05)
    static let selectionFill = Color.primary.opacity(0.085)
    /// The one border colour. `separatorColor` already follows light, dark and
    /// Increase Contrast, so nothing needs a second, stronger variant.
    static let hairline = Color(nsColor: .separatorColor)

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

// MARK: - Borders & Spacing

/// The app's one spacing scale. Columns share a header height, and everything in
/// a column starts on the same gutter, so borders and text line up across pages.
enum OutBuildMetrics {
    /// Rail tile, sidebar title, toolbar and inspector title. No line runs
    /// under it; panes that scroll beneath it use `outbuildScrollEdge`.
    static let header: CGFloat = 60
    /// Filter and action bars under the header.
    static let bar: CGFloat = 44
    /// Leading and trailing edge of a page: toolbar, headings, rows and text.
    static let gutter: CGFloat = 24
    /// The same edge in the narrow columns: sidebar, lists and inspector.
    static let columnGutter: CGFloat = 16
    /// A rounded row's fill sits this far outside its text.
    static let rowInset: CGFloat = 8
    static let rowRadius: CGFloat = 8
    static let listColumn: CGFloat = 290
    /// Longest comfortable line for prose. Readers center this in their pane.
    static let reading: CGFloat = 760
    /// A page this wide lays its sections out in two columns.
    static let twoColumns: CGFloat = 860
    static let sheet: CGFloat = 20
}

/// The one border: a single point in the separator colour. Use this in place of
/// `Divider` outside menus, where SwiftUI's own weight and opacity vary.
struct Hairline: View {
    var axis: Axis = .horizontal

    var body: some View {
        Rectangle().fill(OutBuildTheme.hairline)
            .frame(width: axis == .vertical ? 1 : nil, height: axis == .horizontal ? 1 : nil)
            .accessibilityHidden(true)
    }
}

// MARK: - Progressive macOS 26/27 Liquid Glass Modifiers

/// One top-edge fade for independently scrolling panes.
private struct OutBuildScrollFade: ViewModifier {
    private static let reach: CGFloat = 22
    private static let fadeInDistance: CGFloat = 8
    let canvas: Color?
    let softBottom: Bool

    @State private var scrollDepth = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        withoutSystemEdge(content)
            .onScrollGeometryChange(for: Int.self) { geometry in
                let distance = geometry.contentOffset.y + geometry.contentInsets.top
                return Int(min(max(distance, 0), Self.fadeInDistance).rounded())
            } action: { _, depth in
                scrollDepth = depth
            }
            .modifier(TopFade(canvas: canvas, strength: strength, reach: Self.reach))
    }

    private var strength: Double {
        reduceMotion ? (scrollDepth > 0 ? 1 : 0) : Double(scrollDepth) / Double(Self.fadeInDistance)
    }

    @ViewBuilder
    private func withoutSystemEdge(_ content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .scrollEdgeEffectHidden(true, for: .top)
                .scrollEdgeEffectStyle(softBottom ? .soft : .automatic, for: .bottom)
        } else {
            content
        }
    }
}

/// An opaque pane blurs into its own colour. On a translucent one any layer on top
/// shows as a strip, because it can't match what is behind the window, so there the
/// content itself fades out.
private struct TopFade: ViewModifier {
    let canvas: Color?
    let strength: Double
    let reach: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if let canvas {
            content.overlay(alignment: .top) {
                backdrop(canvas)
                    .frame(height: reach)
                    .mask { ramp { $0 } }
                    .opacity(strength)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        } else {
            content.mask {
                VStack(spacing: 0) {
                    ramp { 1 - strength * $0 }.frame(height: reach)
                    Color.black
                }
                .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
            }
        }
    }

    /// Strongest at the header and gone at the end of the reach.
    private func ramp(_ opacity: (Double) -> Double) -> LinearGradient {
        LinearGradient(stops: [(1, 0), (0.72, 0.3), (0.2, 0.7), (0, 1)].map { fade, location in
            .init(color: .black.opacity(opacity(fade)), location: location)
        }, startPoint: .top, endPoint: .bottom)
    }

    @ViewBuilder
    private func backdrop(_ canvas: Color) -> some View {
        if reduceTransparency {
            Rectangle().fill(canvas)
        } else {
            Rectangle().fill(.ultraThinMaterial).overlay {
                LinearGradient(colors: [canvas, canvas.opacity(0.55)], startPoint: .top, endPoint: .bottom)
            }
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
                        .strokeBorder(OutBuildTheme.hairline, lineWidth: 1)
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
                .overlay(Capsule().strokeBorder(OutBuildTheme.hairline, lineWidth: 1))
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
    var body: some View {
        ViewThatFits(in: .horizontal) {
            filterPicker.pickerStyle(.segmented).fixedSize()
            filterPicker.pickerStyle(.menu)
        }
    }

    private var filterPicker: some View {
        Picker("Filter", selection: $selection) {
            ForEach(options) { option in
                if let total = count?(option), total > 0 {
                    Text("\(label(option)) (\(total))").tag(option)
                } else {
                    Text(label(option)).tag(option)
                }
            }
        }.labelsHidden()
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
    /// Match the pane's canvas, or pass nil for a translucent pane.
    func outbuildScrollEdge(canvas: Color? = OutBuildTheme.windowCanvas, softBottom: Bool = false) -> some View {
        modifier(OutBuildScrollFade(canvas: canvas, softBottom: softBottom))
    }

    /// A bar under the header or a page heading: fixed height, shared gutter and
    /// the border below it.
    func outbuildBar(gutter: CGFloat = OutBuildMetrics.gutter) -> some View {
        padding(.horizontal, gutter)
            .frame(maxWidth: .infinity)
            .frame(height: OutBuildMetrics.bar)
            .overlay(alignment: .bottom) { Hairline() }
    }

    /// Prose at one line length, centered in whatever width its pane has.
    func outbuildReading() -> some View {
        frame(maxWidth: OutBuildMetrics.reading, alignment: .leading)
            .padding(.horizontal, OutBuildMetrics.gutter)
            .frame(maxWidth: .infinity)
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
