import SwiftUI

enum MascotState: String {
    case idle, thinking, working, waiting, success, failure
    var label: String {
        switch self {
        case .idle: return "待机中"
        case .thinking: return "正在思考"
        case .working: return "正在执行任务"
        case .waiting: return "正在等待确认"
        case .success: return "任务已完成"
        case .failure: return "任务执行失败"
        }
    }
}

/// 轻抖原创吉祥物「小轻」：一颗液态玻璃水滴，内含播放三角。
/// 纯 SwiftUI 形状绘制，与 App Icon 同一设计语言；不同状态有不同表情与动画。
struct MascotView: View {
    var state: MascotState = .idle
    var size: CGFloat = 96
    @State private var bob = false
    @State private var blink = false

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.accentDeep.opacity(0.18)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            // droplet body
            DropletShape()
                .fill(LinearGradient(colors: [Color.white.opacity(0.95), Theme.accent.opacity(0.85)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.62, height: size * 0.72)
                .shadow(color: Theme.accentDeep.opacity(0.35), radius: size * 0.06, y: size * 0.03)
            // highlight
            Ellipse()
                .fill(Color.white.opacity(0.75))
                .frame(width: size * 0.14, height: size * 0.24)
                .rotationEffect(.degrees(24))
                .offset(x: -size * 0.16, y: -size * 0.14)
            face
                .offset(y: size * 0.05)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 1))
        .offset(y: bob ? -size * 0.03 : size * 0.03)
        .animation(.easeInOut(duration: state == .thinking || state == .working ? 0.7 : 1.6)
            .repeatForever(autoreverses: true), value: bob)
        .onAppear {
            bob = true
            blink = true
        }
        .accessibilityLabel("轻抖 AI 吉祥物小轻，\(state.label)")
    }

    @ViewBuilder
    private var face: some View {
        let eyeW = size * 0.075
        VStack(spacing: size * 0.045) {
            HStack(spacing: size * 0.16) {
                eye(width: eyeW)
                eye(width: eyeW)
            }
            mouth
        }
    }

    private func eye(width: CGFloat) -> some View {
        let closed = state == .success
        return Capsule()
            .fill(Color(red: 0.05, green: 0.16, blue: 0.30))
            .frame(width: width, height: closed ? width * 0.35 : width * 1.5)
            .scaleEffect(y: blink && state == .idle ? 0.92 : 1.0)
            .animation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true), value: blink)
    }

    @ViewBuilder
    private var mouth: some View {
        switch state {
        case .success, .idle:
            MouthArc()
                .stroke(Color(red: 0.05, green: 0.16, blue: 0.30),
                        style: StrokeStyle(lineWidth: max(2, size * 0.028), lineCap: .round))
                .frame(width: size * 0.20, height: size * 0.09)
        case .thinking, .working:
            Circle()
                .fill(Color(red: 0.05, green: 0.16, blue: 0.30))
                .frame(width: size * 0.07, height: size * 0.07)
        case .waiting:
            Capsule()
                .fill(Color(red: 0.05, green: 0.16, blue: 0.30))
                .frame(width: size * 0.14, height: max(2, size * 0.028))
        case .failure:
            MouthArc()
                .stroke(Color(red: 0.05, green: 0.16, blue: 0.30),
                        style: StrokeStyle(lineWidth: max(2, size * 0.028), lineCap: .round))
                .frame(width: size * 0.20, height: size * 0.09)
                .rotationEffect(.degrees(180))
        }
    }
}

struct DropletShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY + h * 0.68),
                   control1: CGPoint(x: rect.midX + w * 0.10, y: rect.minY + h * 0.30),
                   control2: CGPoint(x: rect.maxX, y: rect.minY + h * 0.42))
        p.addArc(center: CGPoint(x: rect.midX, y: rect.minY + h * 0.68),
                 radius: w / 2, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        p.addCurve(to: CGPoint(x: rect.midX, y: rect.minY),
                   control1: CGPoint(x: rect.minX, y: rect.minY + h * 0.42),
                   control2: CGPoint(x: rect.midX - w * 0.10, y: rect.minY + h * 0.30))
        p.closeSubpath()
        return p
    }
}

struct MouthArc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addArc(center: CGPoint(x: rect.midX, y: rect.minY),
                 radius: rect.width / 2, startAngle: .degrees(15), endAngle: .degrees(165), clockwise: false)
        return p
    }
}
