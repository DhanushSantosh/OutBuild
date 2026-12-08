import AppKit
import SwiftUI

/// OutBuild Unified Design System v3.1 — Machined Graphite · Signal Aurora
/// Native macOS semantic colors, typography helpers, and progressive macOS 26+ Liquid Glass modifiers.
enum OutBuildTheme {
    // MARK: - Dynamic Appearance-Aware Colors

    static let canvas = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.035, green: 0.035, blue: 0.043, alpha: 1.0),   // #09090B
        light: NSColor(srgbRed: 0.965, green: 0.961, blue: 0.941, alpha: 1.0)   // #F6F5F0
    ))

    static let base = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.051, green: 0.051, blue: 0.063, alpha: 1.0),   // #0D0D10
        light: NSColor(srgbRed: 0.980, green: 0.976, blue: 0.961, alpha: 1.0)   // #FAF9F5
    ))

    static let surface = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.075, green: 0.075, blue: 0.090, alpha: 1.0),   // #131317
        light: NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0)   // #FFFFFF
    ))

    static let hover = Color(nsColor: dynamicColor(
        dark: NSColor(srgbRed: 0.102, green: 0.102, blue: 0.125, alpha: 1.0),   // #1A1A20
        light: NSColor(srgbRed: 0.937, green: 0.925, blue: 0.894, alpha: 1.0)   // #EFECE4
    ))

    static let hairline = Color(nsColor: dynamicColor(
        dark: NSColor(white: 1.0, alpha: 0.09),
        light: NSColor(srgbRed: 0.102, green: 0.098, blue: 0.086, alpha: 0.11)
    ))

    static let hairlineStrong = Color(nsColor: dynamicColor(
        dark: NSColor(white: 1.0, alpha: 0.17),
        light: NSColor(srgbRed: 0.102, green: 0.098, blue: 0.086, alpha: 0.22)
    ))

    // MARK: - Signal Aurora & Semantic Accents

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
        dark: NSColor(srgbRed: 0.898, green: 0.580, blue: 0.102, alpha: 1.0),   // #E5941A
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

    static let auroraHairline = LinearGradient(
        colors: [signal, auroraIndigo, verified],
        startPoint: .leading,
        endPoint: .trailing
    )

    // MARK: - Radii

    static let instrumentRadius: CGFloat = 6
    static let cardRadius: CGFloat = 10

    // MARK: - Appearance Preference

    enum AppearancePreference: String, CaseIterable, Identifiable {
        case system = "system"
        case dark = "dark"
        case light = "light"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .system: return "System"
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

// MARK: - Progressive macOS 26+ Liquid Glass & Surface Modifiers

struct OutBuildScrollEdgeModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

struct OutBuildGlassActionStyle: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                content
                    .buttonStyle(.glassProminent)
                    .tint(OutBuildTheme.signal)
            } else {
                content
                    .buttonStyle(.glass)
            }
        } else {
            if prominent {
                content
                    .buttonStyle(.borderedProminent)
                    .tint(OutBuildTheme.signal)
            } else {
                content
                    .buttonStyle(.bordered)
            }
        }
    }
}

struct OutBuildFloatingGlassCapsule: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer {
                content
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .glassEffect(.regular, in: .capsule)
            }
        } else {
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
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

struct OutBuildCardModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: OutBuildTheme.cardRadius, style: .continuous)
                    .fill(OutBuildTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OutBuildTheme.cardRadius, style: .continuous)
                    .strokeBorder(
                        contrast == .increased ? OutBuildTheme.hairlineStrong : OutBuildTheme.hairline,
                        lineWidth: 1
                    )
            )
    }
}

extension View {
    func outbuildScrollEdge() -> some View {
        modifier(OutBuildScrollEdgeModifier())
    }

    func outbuildGlassButton(prominent: Bool = false) -> some View {
        modifier(OutBuildGlassActionStyle(prominent: prominent))
    }

    func outbuildFloatingGlassCapsule() -> some View {
        modifier(OutBuildFloatingGlassCapsule())
    }

    func outbuildCard(padding: CGFloat = 16) -> some View {
        modifier(OutBuildCardModifier(padding: padding))
    }
}
