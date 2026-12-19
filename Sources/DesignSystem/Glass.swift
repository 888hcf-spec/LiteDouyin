import SwiftUI

/// Liquid Glass helpers. On iOS 26+ these use Apple's official
/// `.glassEffect` / `GlassEffectContainer` APIs; on iOS 17–25 they fall
/// back to system materials. Glass is reserved for navigation, status
/// capsules and floating controls so text stays readable.
///
/// 回退路径（iOS 17–25）用左上高光渐变描边模拟玻璃边缘反光；
/// iOS 26+ 的 glassEffect 自带高光，不再叠加。
private func glassHighlightStroke() -> LinearGradient {
    LinearGradient(colors: [Color.white.opacity(0.35), Color.primary.opacity(0.08)],
                   startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct GlassCapsuleModifier: ViewModifier {
    var tint: Color? = nil
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                content.glassEffect(.regular.tint(tint), in: .capsule)
            } else {
                content.glassEffect(.regular, in: .capsule)
            }
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(glassHighlightStroke(), lineWidth: 0.75))
        }
    }
}

struct GlassCircleModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: .circle)
        } else {
            content
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(glassHighlightStroke(), lineWidth: 0.75))
        }
    }
}

struct GlassRoundedModifier: ViewModifier {
    var radius: CGFloat = 20
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(glassHighlightStroke(), lineWidth: 0.75))
        }
    }
}

extension View {
    func glassCapsule(tint: Color? = nil) -> some View { modifier(GlassCapsuleModifier(tint: tint)) }
    func glassCircle() -> some View { modifier(GlassCircleModifier()) }
    func glassRounded(radius: CGFloat = 20) -> some View { modifier(GlassRoundedModifier(radius: radius)) }
}

/// Groups glass elements so they blend like native Liquid Glass on iOS 26+.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

enum Theme {
    static let accent = Color(red: 0.227, green: 0.761, blue: 0.914) // clear water blue
    static let accentDeep = Color(red: 0.10, green: 0.45, blue: 0.85)
    static let like = Color(red: 1.0, green: 0.23, blue: 0.36)
}
