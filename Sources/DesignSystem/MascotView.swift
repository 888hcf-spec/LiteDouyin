import SwiftUI

/// Presentation state of the mascot. This mirrors the agent's *real*
/// execution state (see AgentEngine): `thinking` is only entered while a
/// model request is actually in flight, `working` only while a tool is
/// actually running, and the terminal cases come from the truthful
/// aggregate task status (succeeded / degraded / noData / failed).
enum MascotState: String, Equatable {
    case idle, thinking, working, waiting, success, degraded, noData, failure
    var label: String {
        switch self {
        case .idle: return "待机中"
        case .thinking: return "正在思考"
        case .working: return "正在执行任务"
        case .waiting: return "等待你确认"
        case .success: return "任务已完成"
        case .degraded: return "降级完成"
        case .noData: return "暂无可处理的数据"
        case .failure: return "执行失败"
        }
    }
}

/// 轻抖原创吉祥物「小轻」v1.2.0 精修版：简洁圆润的蓝色柔软团子。
///
/// Design language (original implementation, Dots-*inspired* only in
/// spirit — no copied character, asset or proportions): one smooth,
/// near-spherical soft body in a blue→cyan volumetric gradient with a
/// broad specular sheen and a soft ground shadow; the face is reduced
/// to two simple dark oval eyes with a single highlight and a tiny arc
/// mouth. No crest, feet, belly, blush, brows or other animal/sticker
/// features — the cuteness comes from the round silhouette, the soft
/// material and the expressive gaze, not from decoration. Two tiny
/// nub arms stay tucked against the body and only lift for waiting /
/// success, keeping the outline clean. Pure SwiftUI vector shapes.
///
/// The body is blue in both light and dark appearance; only the halo
/// and ground shadow adapt, so it stays legible in 跟随系统 / 浅色 /
/// 深色. Motion is one lightweight 20 fps `TimelineView` (breathing,
/// gaze, blink, hop); it freezes under Reduce Motion or task pause.
/// No drag/floating: fixed at the Agent page's visual centre.
struct MascotView: View {
    var state: MascotState = .idle
    var size: CGFloat = 120
    /// Task paused (step-boundary pause): freeze motion, half-close eyes.
    var isPaused: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    /// Reference-date seconds when `success` was entered, for the hop.
    @State private var successStartedAt: Double = -10

    private var motionEnabled: Bool { !reduceMotion && !isPaused }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.05, paused: !motionEnabled)) { context in
            let t = motionEnabled
                ? context.date.timeIntervalSinceReferenceDate : 0
            creature(at: t)
        }
        .frame(width: size, height: size)
        .onAppear {
            if state == .success {
                successStartedAt = Date().timeIntervalSinceReferenceDate
            }
        }
        .onChange(of: state) { _, newState in
            if newState == .success {
                successStartedAt = Date().timeIntervalSinceReferenceDate
            }
        }
        .accessibilityLabel("轻抖 AI 吉祥物小轻，\(isPaused ? "已暂停" : state.label)")
    }

    // MARK: - Motion model (deterministic from time)

    private struct Pose {
        var bobY: CGFloat = 0
        var scaleX: CGFloat = 1
        var scaleY: CGFloat = 1
        var tilt: Double = 0
        var gaze: CGSize = .zero
        var armLift: Double = 0
        var blink: Bool = false
        var badgePulse: CGFloat = 1
    }

    private func pose(at t: Double) -> Pose {
        var p = Pose()
        let s = size
        func wave(_ period: Double, _ phase: Double = 0) -> Double {
            sin((t / period + phase) * 2 * Double.pi)
        }
        switch state {
        case .idle:
            // Slow breathing squash-and-stretch, calm gaze drift.
            p.bobY = CGFloat(wave(3.6)) * s * 0.014
            p.scaleY = 1 + CGFloat(wave(3.6, 0.25)) * 0.014
            p.scaleX = 1 - CGFloat(wave(3.6, 0.25)) * 0.010
            p.gaze = CGSize(width: CGFloat(wave(7.0)) * s * 0.008, height: 0)
        case .thinking:
            // Gaze wanders up and sideways; gentle ponder tilt.
            p.bobY = CGFloat(wave(2.4)) * s * 0.009
            p.tilt = wave(2.8) * 2.0
            p.gaze = CGSize(width: CGFloat(wave(1.9)) * s * 0.024,
                            height: -s * 0.018 + CGFloat(wave(2.6, 0.3)) * s * 0.006)
        case .working:
            // Quicker bob, gaze down at the task, nubs paddling.
            p.bobY = CGFloat(wave(0.72)) * s * 0.018
            p.scaleY = 1 + CGFloat(wave(0.72, 0.25)) * 0.020
            p.scaleX = 1 - CGFloat(wave(0.72, 0.25)) * 0.014
            p.tilt = wave(0.72) * 1.2
            p.gaze = CGSize(width: CGFloat(wave(1.1)) * s * 0.014,
                            height: s * 0.020)
            p.armLift = wave(0.72) * 18
        case .waiting:
            // Nearly still and attentive; badge pulses gently.
            p.bobY = CGFloat(wave(3.0)) * s * 0.006
            p.scaleY = 1 + CGFloat(wave(3.0, 0.25)) * 0.008
            p.badgePulse = 1 + CGFloat(wave(1.6)) * 0.07
        case .success:
            p.bobY = CGFloat(wave(1.8)) * s * 0.009
            let elapsed = t - successStartedAt
            if elapsed >= 0 && elapsed < 0.9 {
                let hop = sin(elapsed / 0.9 * Double.pi)
                p.bobY -= CGFloat(hop) * s * 0.060
                p.scaleY += CGFloat(hop) * 0.04
                p.scaleX -= CGFloat(hop) * 0.025
            }
        case .degraded:
            p.bobY = CGFloat(wave(3.2)) * s * 0.008
            p.tilt = 1.2
            p.gaze = CGSize(width: s * 0.010, height: s * 0.006)
        case .noData:
            p.bobY = CGFloat(wave(3.6)) * s * 0.007
            p.gaze = CGSize(width: s * 0.020, height: s * 0.004)
        case .failure:
            // Gentle droop: slightly squashed, gaze down.
            p.scaleY = 0.965
            p.scaleX = 1.015
            p.tilt = -1.0
            p.gaze = CGSize(width: 0, height: s * 0.022)
        }
        if isPaused {
            p.bobY = 0
            p.gaze = .zero
        }
        if motionEnabled && state != .success && !isPaused {
            let cycle = t.truncatingRemainder(dividingBy: 3.7)
            p.blink = cycle > 3.45 && cycle < 3.58
        }
        return p
    }

    // MARK: - Drawing

    private var bodyGradient: RadialGradient {
        let colors: [Color]
        switch state {
        case .failure:
            colors = [Color(red: 0.45, green: 0.66, blue: 0.95),
                      Color(red: 0.25, green: 0.46, blue: 0.84),
                      Color(red: 0.15, green: 0.30, blue: 0.64)]
        case .degraded, .noData:
            colors = [Color(red: 0.42, green: 0.84, blue: 1.00),
                      Color(red: 0.20, green: 0.58, blue: 0.98),
                      Color(red: 0.10, green: 0.36, blue: 0.84)]
        default:
            colors = [Color(red: 0.45, green: 0.90, blue: 1.00),
                      Color(red: 0.17, green: 0.61, blue: 1.00),
                      Color(red: 0.07, green: 0.33, blue: 0.88)]
        }
        // Light from upper-left gives the soft volumetric sphere feel.
        return RadialGradient(colors: colors,
                              center: UnitPoint(x: 0.36, y: 0.30),
                              startRadius: size * 0.04,
                              endRadius: size * 0.62)
    }

    private var ink: Color { Color(red: 0.03, green: 0.13, blue: 0.32) }

    private func creature(at t: Double) -> some View {
        let s = size
        let p = pose(at: t)
        return ZStack {
            // Ambient halo: stronger on dark, a whisper on light.
            Circle()
                .fill(RadialGradient(
                    colors: [Color(red: 0.20, green: 0.65, blue: 1.0)
                                .opacity(colorScheme == .dark ? 0.28 : 0.14),
                             Color.clear],
                    center: .center, startRadius: s * 0.08, endRadius: s * 0.52))
                .frame(width: s, height: s)
            // Soft ground shadow, breathing with the bob.
            Ellipse()
                .fill(Color.black.opacity(colorScheme == .dark ? 0.45 : 0.15))
                .frame(width: s * (0.50 - p.bobY / max(s, 1) * 0.6),
                       height: s * 0.085)
                .blur(radius: s * 0.02)
                .offset(y: s * 0.44)

            ZStack {
                nubArm(side: -1, pose: p)
                nubArm(side: 1, pose: p)
                bodyShape
                face(pose: p)
            }
            .offset(y: p.bobY)
            .scaleEffect(x: p.scaleX, y: p.scaleY, anchor: .bottom)
            .rotationEffect(.degrees(p.tilt), anchor: .bottom)

            if state == .waiting && !isPaused {
                waitingBadge(pose: p)
            }
            if isPaused {
                pausedBadge
            }
        }
        .frame(width: s, height: s)
    }

    /// One smooth round body: a soft squashed sphere silhouette.
    private var bodyShape: some View {
        let s = size
        return ZStack {
            DotBodyShape()
                .fill(bodyGradient)
                .frame(width: s * 0.80, height: s * 0.80)
                .shadow(color: Color(red: 0.05, green: 0.30, blue: 0.85)
                            .opacity(colorScheme == .dark ? 0.50 : 0.28),
                        radius: s * 0.045, y: s * 0.02)
            // Broad soft sheen, upper left.
            Ellipse()
                .fill(LinearGradient(colors: [Color.white.opacity(0.50),
                                              Color.white.opacity(0.0)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: s * 0.30, height: s * 0.20)
                .rotationEffect(.degrees(-28))
                .offset(x: -s * 0.16, y: -s * 0.24)
                .blur(radius: s * 0.015)
            // Faint bottom bounce light for thickness.
            Ellipse()
                .fill(Color(red: 0.55, green: 0.90, blue: 1.0).opacity(0.35))
                .frame(width: s * 0.42, height: s * 0.12)
                .offset(y: s * 0.31)
                .blur(radius: s * 0.03)
            // Delicate rim light.
            DotBodyShape()
                .stroke(LinearGradient(colors: [Color.white.opacity(0.55),
                                                Color.white.opacity(0.04)],
                                       startPoint: .topLeading,
                                       endPoint: .bottomTrailing),
                        lineWidth: max(1, s * 0.010))
                .frame(width: s * 0.80, height: s * 0.80)
        }
    }

    /// Tiny nub arm tucked to the body; lifts only for waiting/success,
    /// paddles while working. Keeps the round outline uncluttered.
    private func nubArm(side: CGFloat, pose p: Pose) -> some View {
        let s = size
        let angle: Double
        switch state {
        case .success: angle = Double(side) * -128
        case .waiting: angle = side > 0 ? -138 : 10
        case .working: angle = Double(side) * -26 + (side > 0 ? p.armLift : -p.armLift)
        case .degraded, .noData: angle = Double(side) * -40
        case .failure: angle = Double(side) * -4
        case .thinking: angle = Double(side) * -14
        case .idle: angle = Double(side) * -10
        }
        return Capsule()
            .fill(LinearGradient(
                colors: [Color(red: 0.20, green: 0.58, blue: 0.97),
                         Color(red: 0.09, green: 0.36, blue: 0.86)],
                startPoint: .top, endPoint: .bottom))
            .frame(width: s * 0.115, height: s * 0.26)
            .rotationEffect(.degrees(isPaused ? Double(side) * -8 : angle),
                            anchor: UnitPoint(x: 0.5, y: 0.14))
            .offset(x: side * s * 0.385, y: s * 0.12)
    }

    // MARK: - Face: two simple eyes + tiny mouth, nothing else

    private func face(pose p: Pose) -> some View {
        ZStack {
            eye(side: -1, pose: p)
            eye(side: 1, pose: p)
            mouth
        }
    }

    @ViewBuilder
    private func eye(side: CGFloat, pose p: Pose) -> some View {
        let s = size
        if state == .success && !isPaused {
            // Happy closed arc ^ ^
            SmileArcShape()
                .stroke(ink, style: StrokeStyle(lineWidth: max(2.5, s * 0.030),
                                                lineCap: .round))
                .frame(width: s * 0.14, height: s * 0.075)
                .rotationEffect(.degrees(180))
                .offset(x: side * s * 0.145, y: -s * 0.045)
        } else {
            let lidScale: CGFloat = isPaused ? 0.16
                : (p.blink ? 0.08 : (state == .failure ? 0.74 : 1))
            ZStack {
                // Simple dark oval eye, one soft highlight.
                Ellipse().fill(ink)
                    .frame(width: s * 0.105, height: s * 0.155)
                Circle().fill(Color.white.opacity(0.95))
                    .frame(width: s * 0.032, height: s * 0.032)
                    .offset(x: -s * 0.018, y: -s * 0.032)
            }
            .offset(x: p.gaze.width, y: p.gaze.height)
            .scaleEffect(y: lidScale)
            .offset(x: side * s * 0.145, y: -s * 0.045)
        }
    }

    @ViewBuilder
    private var mouth: some View {
        let s = size
        switch state {
        case .success:
            SmileArcShape()
                .stroke(ink, style: StrokeStyle(lineWidth: max(2.5, s * 0.030),
                                                lineCap: .round))
                .frame(width: s * 0.16, height: s * 0.085)
                .offset(y: s * 0.085)
        case .idle, .waiting:
            SmileArcShape()
                .stroke(ink, style: StrokeStyle(lineWidth: max(2, s * 0.026),
                                                lineCap: .round))
                .frame(width: s * (state == .waiting ? 0.11 : 0.14),
                       height: s * 0.065)
                .offset(y: s * 0.085)
        case .degraded:
            SmileArcShape()
                .stroke(ink, style: StrokeStyle(lineWidth: max(2, s * 0.026),
                                                lineCap: .round))
                .frame(width: s * 0.10, height: s * 0.05)
                .offset(x: s * 0.010, y: s * 0.09)
        case .thinking:
            Circle().fill(ink)
                .frame(width: s * 0.045, height: s * 0.045)
                .offset(x: s * 0.04, y: s * 0.10)
        case .working:
            SmileArcShape()
                .stroke(ink, style: StrokeStyle(lineWidth: max(2.5, s * 0.030),
                                                lineCap: .round))
                .frame(width: s * 0.13, height: s * 0.07)
                .offset(y: s * 0.09)
        case .noData:
            Circle().fill(ink)
                .frame(width: s * 0.05, height: s * 0.05)
                .offset(y: s * 0.10)
        case .failure:
            SmileArcShape()
                .stroke(ink, style: StrokeStyle(lineWidth: max(2, s * 0.026),
                                                lineCap: .round))
                .frame(width: s * 0.11, height: s * 0.055)
                .rotationEffect(.degrees(180))
                .offset(y: s * 0.115)
        }
    }

    // MARK: - Badges

    private func waitingBadge(pose p: Pose) -> some View {
        let s = size
        return ZStack {
            Circle().fill(Color.orange)
                .frame(width: s * 0.19, height: s * 0.19)
                .shadow(color: Color.orange.opacity(0.45), radius: s * 0.03, y: 2)
            Text("!")
                .font(.system(size: s * 0.125, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white)
        }
        .scaleEffect(p.badgePulse)
        .offset(x: s * 0.34, y: -s * 0.34)
        .accessibilityHidden(true)
    }

    private var pausedBadge: some View {
        let s = size
        return ZStack {
            Circle().fill(Color.gray)
                .frame(width: s * 0.19, height: s * 0.19)
            Image(systemName: "pause.fill")
                .font(.system(size: s * 0.085, weight: .bold))
                .foregroundStyle(Color.white)
        }
        .offset(x: s * 0.34, y: -s * 0.34)
        .accessibilityHidden(true)
    }
}

// MARK: - Vector shapes (original, drawn for 小轻）

/// Soft round dot body: full crown, gently flattened base so it sits
/// like a plush ball rather than a perfect circle.
struct DotBodyShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * w, y: rect.minY + y * h)
        }
        var p = Path()
        p.move(to: pt(0.50, 0.015))
        p.addCurve(to: pt(0.985, 0.52),
                   control1: pt(0.80, 0.03), control2: pt(0.99, 0.24))
        p.addCurve(to: pt(0.76, 0.955),
                   control1: pt(0.99, 0.78), control2: pt(0.93, 0.93))
        p.addCurve(to: pt(0.24, 0.955),
                   control1: pt(0.62, 1.00), control2: pt(0.38, 1.00))
        p.addCurve(to: pt(0.015, 0.52),
                   control1: pt(0.07, 0.93), control2: pt(0.01, 0.78))
        p.addCurve(to: pt(0.50, 0.015),
                   control1: pt(0.01, 0.24), control2: pt(0.20, 0.03))
        p.closeSubpath()
        return p
    }
}

/// Smile arc (rotate 180° for a frown / happy closed eye).
struct SmileArcShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addArc(center: CGPoint(x: rect.midX, y: rect.minY),
                 radius: rect.width / 2,
                 startAngle: .degrees(18), endAngle: .degrees(162),
                 clockwise: false)
        return p
    }
}
