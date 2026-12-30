import SwiftUI
import UIKit
import PiksCore

public struct AccentPreset: Equatable, Identifiable, Sendable {
    public let name: String
    public let hex: String
    public var id: String { hex }
}

/// Exact 8 accent presets from Piks Web & Android.
public let PIKS_ACCENT_PRESETS: [AccentPreset] = [
    AccentPreset(name: "Piks Blue", hex: "#448AFF"),
    AccentPreset(name: "Indigo", hex: "#5C6BC0"),
    AccentPreset(name: "Violet", hex: "#7C3AED"),
    AccentPreset(name: "Cyan", hex: "#0891B2"),
    AccentPreset(name: "Emerald", hex: "#10B981"),
    AccentPreset(name: "Amber", hex: "#F59E0B"),
    AccentPreset(name: "Coral", hex: "#F43F5E"),
    AccentPreset(name: "Red", hex: "#EF4444"),
]

public struct PiksColorTokens: Equatable, Sendable {
    public let isDark: Bool
    public let canvas: Color
    public let surface: Color
    public let surfaceRaised: Color
    public let surfaceSubtle: Color
    public let ink: Color
    public let muted: Color
    public let subtle: Color
    public let border: Color
    public let borderStrong: Color
    public let accent: Color
    public let accentHover: Color
    public let accentSoft: Color
    public let accentInk: Color
    public let danger: Color
    public let dangerSoft: Color
    public let warning: Color
    public let warningSoft: Color
    public let success: Color
    public let successSoft: Color

    /// Gallery Daylight (Light Mode)
    public static let lightBase = PiksColorTokens(
        isDark: false,
        canvas: Color(hex: 0xF6F7F9),
        surface: Color(hex: 0xFFFFFF),
        surfaceRaised: Color(hex: 0xFFFFFF),
        surfaceSubtle: Color(hex: 0xEEF0F5),
        ink: Color(hex: 0x0F131A),
        muted: Color(hex: 0x525B6B),
        subtle: Color(hex: 0x7B8496),
        border: Color(hex: 0x0F131A).opacity(0.085),
        borderStrong: Color(hex: 0x0F131A).opacity(0.15),
        accent: Color(hex: 0x448AFF),
        accentHover: Color(hex: 0x2979FF),
        accentSoft: Color(hex: 0x448AFF).opacity(0.12),
        accentInk: Color(hex: 0x1E40AF),
        danger: Color(hex: 0xE11D48),
        dangerSoft: Color(hex: 0xE11D48).opacity(0.10),
        warning: Color(hex: 0xD97706),
        warningSoft: Color(hex: 0xD97706).opacity(0.12),
        success: Color(hex: 0x059669),
        successSoft: Color(hex: 0x059669).opacity(0.11)
    )

    /// One Dark Pro (Dark Mode)
    public static let darkBase = PiksColorTokens(
        isDark: true,
        canvas: Color(hex: 0x282C34),
        surface: Color(hex: 0x21252B),
        surfaceRaised: Color(hex: 0x2C313A),
        surfaceSubtle: Color(hex: 0x323842),
        ink: Color(hex: 0xDCDFE4),
        muted: Color(hex: 0xABB2BF),
        subtle: Color(hex: 0x7F848E),
        border: Color(hex: 0xABB2BF).opacity(0.13),
        borderStrong: Color(hex: 0xABB2BF).opacity(0.24),
        accent: Color(hex: 0x448AFF),
        accentHover: Color(hex: 0x69A2FF),
        accentSoft: Color(hex: 0x448AFF).opacity(0.18),
        accentInk: Color(hex: 0xBFDBFE),
        danger: Color(hex: 0xE06C75),
        dangerSoft: Color(hex: 0xE06C75).opacity(0.16),
        warning: Color(hex: 0xE5C07B),
        warningSoft: Color(hex: 0xE5C07B).opacity(0.16),
        success: Color(hex: 0x98C379),
        successSoft: Color(hex: 0x98C379).opacity(0.15)
    )

    public static func resolved(isDark: Bool, accentHex: String) -> PiksColorTokens {
        let base = isDark ? darkBase : lightBase
        let (r, g, b) = parseHexRgb(accentHex)
        let accent = Color(red: r, green: g, blue: b)
        let hover = isDark
            ? mixRgb(r, g, b, with: (1, 1, 1), weight: 0.16)
            : mixRgb(r, g, b, with: (0, 0, 0), weight: 0.14)
        let ink = isDark
            ? mixRgb(r, g, b, with: (1, 1, 1), weight: 0.62)
            : mixRgb(r, g, b, with: (0, 0, 0), weight: 0.32)
        let soft = accent.opacity(isDark ? 0.18 : 0.12)
        return PiksColorTokens(
            isDark: base.isDark,
            canvas: base.canvas,
            surface: base.surface,
            surfaceRaised: base.surfaceRaised,
            surfaceSubtle: base.surfaceSubtle,
            ink: base.ink,
            muted: base.muted,
            subtle: base.subtle,
            border: base.border,
            borderStrong: base.borderStrong,
            accent: accent,
            accentHover: hover,
            accentSoft: soft,
            accentInk: ink,
            danger: base.danger,
            dangerSoft: base.dangerSoft,
            warning: base.warning,
            warningSoft: base.warningSoft,
            success: base.success,
            successSoft: base.successSoft
        )
    }

    public static func parseHexRgb(_ hex: String) -> (Double, Double, Double) {
        let normalized = (SettingsStore.normalizeAccentHex(hex) ?? SettingsStore.defaultAccentColorHex)
            .replacingOccurrences(of: "#", with: "")
        let val = UInt64(normalized, radix: 16) ?? 0x448AFF
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return (r, g, b)
    }

    private static func mixRgb(
        _ r: Double, _ g: Double, _ b: Double,
        with target: (Double, Double, Double),
        weight: Double
    ) -> Color {
        let wA = 1.0 - weight
        return Color(
            red: min(1, max(0, r * wA + target.0 * weight)),
            green: min(1, max(0, g * wA + target.1 * weight)),
            blue: min(1, max(0, b * wA + target.2 * weight))
        )
    }
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    init(accentHex: String) {
        let (r, g, b) = PiksColorTokens.parseHexRgb(accentHex)
        self.init(red: r, green: g, blue: b)
    }
}

public extension Font {
    /// Maps a base point size to its Apple HIG TextStyle so Outfit scales along the right
    /// Dynamic Type curve (headlines don't blow up like body text; captions stay crisp & readable).
    static func piksTextStyle(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case 30...: return .largeTitle
        case 24..<30: return .title
        case 20..<24: return .title2
        case 17..<20: return .title3
        case 15.5..<17: return .headline
        case 14.5..<15.5: return .body
        case 13.5..<14.5: return .subheadline
        case 12.5..<13.5: return .footnote
        case 11.5..<12.5: return .caption
        default: return .caption2
        }
    }

    static func piks(
        _ size: CGFloat,
        weight: Font.Weight = .regular,
        relativeTo style: Font.TextStyle? = nil
    ) -> Font {
        // Gently lift small point sizes for comfortable readability across all users
        // while keeping headlines & overall layout crisp and uncluttered.
        let readableSize: CGFloat
        if size >= 16 {
            readableSize = size
        } else if size >= 13 {
            readableSize = size + 1.0
        } else if size >= 11.5 {
            readableSize = max(13.0, size + 1.5)
        } else {
            readableSize = size + 1.0
        }
        return Font.custom("Outfit", size: readableSize, relativeTo: style ?? piksTextStyle(for: readableSize)).weight(weight)
    }

    /// Semantic Outfit text styles preserving Piks' clean visual proportions while scaling natively with Dynamic Type.
    static func piks(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        let baseSize: CGFloat
        switch style {
        case .largeTitle: baseSize = 32
        case .title: baseSize = 26
        case .title2: baseSize = 22
        case .title3: baseSize = 18.5
        case .headline: baseSize = 17
        case .callout: baseSize = 16
        case .body: baseSize = 16
        case .subheadline: baseSize = 15
        case .footnote: baseSize = 14
        case .caption: baseSize = 13.5
        case .caption2: baseSize = 12.5
        @unknown default: baseSize = 16
        }
        return Font.custom("Outfit", size: baseSize, relativeTo: style).weight(weight)
    }

    /// Dynamic-Type-scaling monospaced font for recovery keys, diagnostics, and technical labels.
    static func piksMono(_ style: Font.TextStyle = .caption, weight: Font.Weight = .regular) -> Font {
        Font.system(style, design: .monospaced, weight: weight)
    }
}

private struct PiksColorsKey: EnvironmentKey {
    static let defaultValue: PiksColorTokens = .darkBase
}

public extension EnvironmentValues {
    var piksColors: PiksColorTokens {
        get { self[PiksColorsKey.self] }
        set { self[PiksColorsKey.self] = newValue }
    }
}

public extension View {
    /// Native iOS 26+ Liquid Glass collapsing tab bar (matching Sanka & Reddit):
    /// minimizes smoothly on scroll down and expands back at top or on tap.
    @ViewBuilder
    func piksTabBarMinimizeOnScroll(enabled: Bool = true) -> some View {
        if #available(iOS 26.0, *) {
            // Keep identical view identity when `enabled` flips so SwiftUI never resets TabView child @State!
            self.tabBarMinimizeBehavior(enabled ? .onScrollDown : .never)
        } else {
            self
        }
    }
}
