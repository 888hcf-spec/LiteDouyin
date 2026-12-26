import SwiftUI
import UIKit

/// Appearance mode: 跟随系统 (default) / 浅色 / 深色.
///
/// The stored value lives in `AppStore.appearanceRaw`
/// (`@AppStorage("appearance")`, default "system") and is applied with
/// `preferredColorScheme` (system = nil, light = .light, dark = .dark),
/// so switching in Settings takes effect immediately, no restart.
///
/// `-appearance light|dark|system` launch argument overrides the stored
/// value for the current run only (CI screenshots / debugging). It is
/// never written back to UserDefaults.
enum LDAppearance: String, CaseIterable {
    case system
    case light
    case dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// Pure parser, kept separate so it can be unit-tested.
    static func parse(arguments: [String]) -> LDAppearance? {
        guard let index = arguments.firstIndex(of: "-appearance"),
              index + 1 < arguments.count else { return nil }
        return LDAppearance(rawValue: arguments[index + 1])
    }

    /// Launch-argument override for this run, if any (debug/CI only).
    static var launchOverride: LDAppearance? {
        parse(arguments: ProcessInfo.processInfo.arguments)
    }

    /// Effective scheme to hand to `preferredColorScheme`: the launch
    /// override wins over the stored preference; unknown stored values
    /// fall back to 跟随系统.
    static func effectiveColorScheme(storedRaw: String) -> ColorScheme? {
        if let override = launchOverride { return override.colorScheme }
        return (LDAppearance(rawValue: storedRaw) ?? .system).colorScheme
    }
}

/// Unified design tokens. Every token is a dynamic color with a light
/// and a dark value, resolved from the current trait collection, so all
/// pages follow 跟随系统 / 浅色 / 深色 automatically once
/// `preferredColorScheme` is set — no per-page colorScheme plumbing and
/// no leftover fixed backgrounds or text colors.
///
/// Light: soft off-white page, white cards, near-black text.
/// Dark: refined near-black page (not a forced #000000 system),
/// white-at-low-opacity surfaces, white text.
/// Pure black is reserved for the app icon and the immersive video
/// area (see the fixed `onVideo` tokens below).
enum LDTheme {
    // MARK: - Dynamic color helper

    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat,
                            _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    // MARK: - Backgrounds and surfaces
    // light #F6F6F7 / dark #0B0B0D
    static let background = dynamic(light: rgb(0.965, 0.965, 0.969),
                                    dark: rgb(0.043, 0.043, 0.051))
    // Card / grouped-row fill: light #FFFFFF / dark white 6%
    static let surface = dynamic(light: rgb(1, 1, 1),
                                 dark: rgb(1, 1, 1, 0.06))
    // Chip / secondary-button fill: light black 6% / dark white 10%
    static let surfaceElevated = dynamic(light: rgb(0, 0, 0, 0.06),
                                         dark: rgb(1, 1, 1, 0.10))
    // Standalone input fill: light #FFFFFF / dark white 8%
    static let inputFill = dynamic(light: rgb(1, 1, 1),
                                   dark: rgb(1, 1, 1, 0.08))
    // Hairline: light black 9% / dark white 11%
    static let separator = dynamic(light: rgb(0, 0, 0, 0.09),
                                   dark: rgb(1, 1, 1, 0.11))

    // MARK: - Text
    // light #141417 / dark #FFFFFF
    static let textPrimary = dynamic(light: rgb(0.078, 0.078, 0.090),
                                     dark: rgb(1, 1, 1))
    // light black 56% / dark white 62%
    static let textSecondary = dynamic(light: rgb(0, 0, 0, 0.56),
                                       dark: rgb(1, 1, 1, 0.62))
    // light black 38% / dark white 42%
    static let textTertiary = dynamic(light: rgb(0, 0, 0, 0.38),
                                      dark: rgb(1, 1, 1, 0.42))

    // MARK: - Accents (Douyin cyan / pink, used sparingly)
    // Cyan is deepened in light mode so text/icons stay readable on white:
    // light #0090A0 / dark #25F4EE
    static let accentCyan = dynamic(light: rgb(0, 0.565, 0.627),
                                    dark: rgb(0.145, 0.957, 0.933))
    // light #E8264A / dark #FE2C55
    static let accentPink = dynamic(light: rgb(0.910, 0.149, 0.290),
                                    dark: rgb(0.996, 0.173, 0.333))
    // Deeper cyan for gradients: light #00707E / dark #0E7C8C
    static let accentDeep = dynamic(light: rgb(0, 0.439, 0.494),
                                    dark: rgb(0.055, 0.486, 0.549))

    // MARK: - Semantic
    static let success = dynamic(light: rgb(0.086, 0.545, 0.208),
                                 dark: rgb(0.204, 0.780, 0.349))
    static let warning = dynamic(light: rgb(0.780, 0.416, 0),
                                 dark: rgb(1, 0.624, 0.039))
    static let destructive = dynamic(light: rgb(0.839, 0.110, 0.110),
                                     dark: rgb(1, 0.271, 0.227))
    static let favorite = dynamic(light: rgb(0.851, 0.588, 0),
                                  dark: rgb(1, 0.839, 0.039))
    /// 「示例」badge: fixed orange with white text in both modes.
    static let sampleBadge = Color(red: 0.929, green: 0.475, blue: 0.055)

    // MARK: - Immersive video area (fixed dark in both modes)
    static let videoBackground = Color.black
    static let textOnVideo = Color.white
    static let textOnVideoSecondary = Color.white.opacity(0.82)
    static let accentCyanOnVideo = Color(red: 0.145, green: 0.957, blue: 0.933)
    static let accentPinkOnVideo = Color(red: 0.996, green: 0.173, blue: 0.333)
    static let favoriteOnVideo = Color(red: 1, green: 0.839, blue: 0.039)
    static let scrim = Color.black.opacity(0.55)

    // MARK: - Toast (inverse of the page)
    static let toastBackground = dynamic(light: rgb(0.078, 0.078, 0.090),
                                         dark: rgb(1, 1, 1))
    static let toastText = dynamic(light: rgb(1, 1, 1),
                                   dark: rgb(0.078, 0.078, 0.090))

    // MARK: - Metrics
    static let cornerRadiusCard: CGFloat = 16
    static let cornerRadiusControl: CGFloat = 12
    static let cornerRadiusSmall: CGFloat = 8

    // MARK: - Legacy aliases (Agent / Mascot / app tint keep compiling)
    static var accent: Color { accentCyan }
    static var like: Color { accentPink }
}

/// Backwards-compatible name; new code should use `LDTheme`.
typealias Theme = LDTheme

// MARK: - Page modifiers

/// Applies the effective appearance (stored preference, or the
/// `-appearance` launch override) plus the unified page background,
/// text color, tint, navigation-bar background and sheet background.
/// Apply to the outermost view of every page/sheet so nothing keeps a
/// stale background or text color when the mode changes.
struct LDPageModifier: ViewModifier {
    @EnvironmentObject var store: AppStore

    func body(content: Content) -> some View {
        content
            .foregroundStyle(LDTheme.textPrimary)
            .tint(LDTheme.accentCyan)
            .background(LDTheme.background.ignoresSafeArea())
            .toolbarBackground(LDTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .presentationBackground(LDTheme.background)
            .preferredColorScheme(
                LDAppearance.effectiveColorScheme(storedRaw: store.appearanceRaw))
    }
}

/// `LDPageModifier` plus List/Form unification: system grouped gray is
/// replaced by the token background, rows sit on `surface`
/// (or directly on `background` for plain lists), hairlines use the
/// separator token. Works for both `List` and `Form`.
struct LDListPageModifier: ViewModifier {
    var grouped: Bool = true

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .listRowBackground(grouped ? LDTheme.surface : LDTheme.background)
            .listRowSeparatorTint(LDTheme.separator)
            .modifier(LDPageModifier())
    }
}

extension View {
    func ldPage() -> some View { modifier(LDPageModifier()) }
    func ldListPage(grouped: Bool = true) -> some View {
        modifier(LDListPageModifier(grouped: grouped))
    }

    /// Card: light surface fill + hairline stroke. Cards are not glass;
    /// glass is reserved for controls / nav / capsules / floating layers.
    func ldCard(radius: CGFloat = LDTheme.cornerRadiusCard) -> some View {
        background(LDTheme.surface,
                   in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(LDTheme.separator, lineWidth: 0.75))
    }

    /// Small label chip (source / state / kind), no blur.
    func ldChip() -> some View {
        background(LDTheme.surfaceElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(LDTheme.separator, lineWidth: 0.75))
    }

    /// Standalone input area: light fill + hairline stroke, no blur,
    /// so typed text stays crisp. Caller provides the padding.
    func ldInput(capsule: Bool = false) -> some View {
        background(LDTheme.inputFill,
                   in: RoundedRectangle(cornerRadius: capsule ? 999 : LDTheme.cornerRadiusControl,
                                        style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: capsule ? 999 : LDTheme.cornerRadiusControl,
                                      style: .continuous)
                .strokeBorder(LDTheme.separator, lineWidth: 0.75))
            .foregroundStyle(LDTheme.textPrimary)
    }
}

// MARK: - Button styles

/// Primary call to action: Douyin pink, white label, both modes.
struct LDPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(isEnabled ? Color.white : LDTheme.textTertiary)
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
            .background(isEnabled ? LDTheme.accentPink : LDTheme.surfaceElevated,
                        in: RoundedRectangle(cornerRadius: LDTheme.cornerRadiusControl,
                                             style: .continuous))
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

/// Secondary action: elevated surface + hairline stroke.
struct LDSecondaryButtonStyle: ButtonStyle {
    var tint: Color = LDTheme.textPrimary
    var compact: Bool = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .subheadline.weight(.semibold) : .headline)
            .foregroundStyle(isEnabled ? tint : LDTheme.textTertiary)
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, compact ? 7 : 11)
            .background(LDTheme.surfaceElevated,
                        in: RoundedRectangle(cornerRadius: compact ? 999 : LDTheme.cornerRadiusControl,
                                             style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: compact ? 999 : LDTheme.cornerRadiusControl,
                                      style: .continuous)
                .strokeBorder(LDTheme.separator, lineWidth: 0.75))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

extension ButtonStyle where Self == LDPrimaryButtonStyle {
    static var ldPrimary: LDPrimaryButtonStyle { LDPrimaryButtonStyle() }
}

extension ButtonStyle where Self == LDSecondaryButtonStyle {
    static var ldSecondary: LDSecondaryButtonStyle { LDSecondaryButtonStyle() }
    static func ldSecondary(tint: Color = LDTheme.textPrimary,
                            compact: Bool = false) -> LDSecondaryButtonStyle {
        LDSecondaryButtonStyle(tint: tint, compact: compact)
    }
}
