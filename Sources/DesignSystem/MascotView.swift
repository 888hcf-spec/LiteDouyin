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
    @State private var breathe = false
    @State private var bounceScale: CGFloat = 1

    /// thinking/working 时轻微呼吸缩放，其余状态不缩放。
    private var breathingScale: CGFloat {
        guard state == .thinking || state == .working else { return 1 }
        return breathe ? 1.04 : 0.98
    }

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
        .overlay(Circle().strokeBorder(
            LinearGradient(colors: [Color.white.opacity(0.65), Color.white.opacity(0.15)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            lineWidth: 1))
        .offset(y: bob ? -size * 0.03 : size * 0.03)
        .scaleEffect(breathingScale * bounceScale)
        .animation(.easeInOut(duration: state == .thinking || state == .working ? 0.7 : 1.6)
            .repeatForever(autoreverses: true), value: bob)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: breathe)
        .onAppear {
            bob = true
            blink = true
            breathe = true
            if state == .success { popSuccess() }
        }
        .onChange(of: state) { _, newState in
            if newState == .success { popSuccess() }
        }
        .accessibilityLabel("轻抖 AI 吉祥物小轻，\(state.label)")
    }

    /// success 时弹跳一次：先放大，再用弹簧动画收回。
    private func popSuccess() {
        bounceScale = 1.12
        withAnimation(.spring(response: 0.38, dampingFraction: 0.45)) {
            bounceScale = 1
        }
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

/// Pure placement math for the draggable floating mascot. All points are
/// mascot centers in the container's coordinate space. Bounds guarantee
/// the mascot never enters the status / navigation bar area at the top,
/// never covers the composer (or tab bar below it) at the bottom, and
/// keeps an edge margin on both sides. Kept side-effect free so it can
/// be unit-tested directly.
struct MascotPlacement {
    /// Gap kept between the mascot edge and the safe-area edges.
    static let edgeMargin: CGFloat = 12
    /// Navigation bar height reserved below the top safe inset, so the
    /// mascot can never slide under the navigation / status bar.
    static let navigationBarHeight: CGFloat = 52
    /// Height reserved at the bottom for the composer, so the mascot
    /// can never cover the input field or the send button. Callers add
    /// extra height when a confirmation bar is also on screen.
    static let bottomReservedHeight: CGFloat = 84
    /// Height reserved at the top inside the Agent page content: mascot
    /// header (92pt mascot + status capsule) plus navigation title zone.
    /// The overlay's GeometryReader safe insets are ~0 (the navigation
    /// bar already consumed them), so without this reservation the old
    /// bounds let the mascot slide over the title / intro / suggestions
    /// (iPhone 13 screen-recording report).
    static let agentTopReservedHeight: CGFloat = 248

    /// Allowed center range for a mascot of `size` inside `container`.
    /// Degenerate containers (smaller than the reserved areas) collapse
    /// to the container midpoint instead of producing inverted bounds.
    static func bounds(size: CGFloat, container: CGSize, safeInsets: EdgeInsets,
                       bottomReserved: CGFloat = MascotPlacement.bottomReservedHeight,
                       topReserved: CGFloat = MascotPlacement.navigationBarHeight) -> CGRect {
        let radius = size / 2
        let minX = safeInsets.leading + edgeMargin + radius
        let maxX = container.width - safeInsets.trailing - edgeMargin - radius
        let minY = safeInsets.top + topReserved + edgeMargin + radius
        let maxY = container.height - safeInsets.bottom - bottomReserved - radius
        let x = maxX >= minX ? minX : container.width / 2
        let y = maxY >= minY ? minY : container.height / 2
        return CGRect(x: x, y: y,
                      width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    /// Clamp a proposed center into the allowed bounds.
    static func clamp(point: CGPoint, size: CGFloat, container: CGSize,
                      safeInsets: EdgeInsets,
                      bottomReserved: CGFloat = MascotPlacement.bottomReservedHeight,
                      topReserved: CGFloat = MascotPlacement.navigationBarHeight) -> CGPoint {
        let area = bounds(size: size, container: container,
                          safeInsets: safeInsets, bottomReserved: bottomReserved,
                          topReserved: topReserved)
        return CGPoint(x: min(max(point.x, area.minX), area.maxX),
                       y: min(max(point.y, area.minY), area.maxY))
    }

    /// Clamp, then snap horizontally to the nearest safe edge.
    static func snap(point: CGPoint, size: CGFloat, container: CGSize,
                     safeInsets: EdgeInsets,
                     bottomReserved: CGFloat = MascotPlacement.bottomReservedHeight,
                      topReserved: CGFloat = MascotPlacement.navigationBarHeight) -> CGPoint {
        let area = bounds(size: size, container: container,
                          safeInsets: safeInsets, bottomReserved: bottomReserved,
                          topReserved: topReserved)
        let clamped = clamp(point: point, size: size, container: container,
                            safeInsets: safeInsets, bottomReserved: bottomReserved,
                            topReserved: topReserved)
        let snappedX = clamped.x < container.width / 2 ? area.minX : area.maxX
        return CGPoint(x: snappedX, y: clamped.y)
    }

    /// Resting position: right safe edge, lower-middle of the chat area,
    /// clear of the header, the suggestion buttons and the composer.
    static func defaultPosition(size: CGFloat, container: CGSize,
                                safeInsets: EdgeInsets,
                                bottomReserved: CGFloat = MascotPlacement.bottomReservedHeight,
                      topReserved: CGFloat = MascotPlacement.navigationBarHeight) -> CGPoint {
        let area = bounds(size: size, container: container,
                          safeInsets: safeInsets, bottomReserved: bottomReserved,
                          topReserved: topReserved)
        return clamp(point: CGPoint(x: area.maxX, y: container.height * 0.68),
                     size: size, container: container,
                     safeInsets: safeInsets, bottomReserved: bottomReserved,
                     topReserved: topReserved)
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


/// Single owner of floating-mascot placement state: drag bounds, edge
/// snapping, and visibility (hidden while a sheet is open, while typing,
/// or while another tab is active). Views feed it the measured container
/// geometry; all math delegates to the pure `MascotPlacement` functions
/// so the rules stay unit-testable. The mascot only ever rests snapped
/// to the left/right safe edge inside the reserved band below the Agent
/// header and above the composer — it cannot cover the status bar,
/// navigation title, intro text, suggestion buttons, input field or
/// tab bar, and tapping it never sends a message.
@MainActor
final class MascotPositionManager: ObservableObject {
    /// Current center; nil means "default safe position".
    @Published private(set) var point: CGPoint?
    @Published private(set) var isDragging = false
    /// True while a sheet/modal is presented or the keyboard is up.
    @Published var isSuppressed = false

    let size: CGFloat = 52
    private var dragStart: CGPoint?

    func currentPoint(container: CGSize, safeInsets: EdgeInsets,
                      bottomReserved: CGFloat) -> CGPoint {
        MascotPlacement.clamp(
            point: point ?? MascotPlacement.defaultPosition(
                size: size, container: container, safeInsets: safeInsets,
                bottomReserved: bottomReserved,
                topReserved: MascotPlacement.agentTopReservedHeight),
            size: size, container: container, safeInsets: safeInsets,
            bottomReserved: bottomReserved,
            topReserved: MascotPlacement.agentTopReservedHeight)
    }

    /// Re-clamp after rotation / resize / tab return / keyboard change.
    func reclamp(container: CGSize, safeInsets: EdgeInsets,
                 bottomReserved: CGFloat) {
        guard container.width > 0, container.height > 0 else { return }
        point = currentPoint(container: container, safeInsets: safeInsets,
                             bottomReserved: bottomReserved)
    }

    func resetToDefault() {
        point = nil
        dragStart = nil
        isDragging = false
    }

    /// Returns true when the gesture ended as a tap (< 8pt movement).
    @discardableResult
    func dragChanged(translation: CGSize, container: CGSize,
                     safeInsets: EdgeInsets, bottomReserved: CGFloat) -> CGPoint {
        if dragStart == nil {
            dragStart = currentPoint(container: container, safeInsets: safeInsets,
                                     bottomReserved: bottomReserved)
            isDragging = true
        }
        guard let start = dragStart else {
            return currentPoint(container: container, safeInsets: safeInsets,
                                bottomReserved: bottomReserved)
        }
        point = MascotPlacement.clamp(
            point: CGPoint(x: start.x + translation.width,
                           y: start.y + translation.height),
            size: size, container: container, safeInsets: safeInsets,
            bottomReserved: bottomReserved,
            topReserved: MascotPlacement.agentTopReservedHeight)
        return point ?? start
    }

    /// Ends the drag: tap restores the start point, drag snaps to edge.
    /// Returns true for a tap (caller may show a status hint only).
    @discardableResult
    func dragEnded(translation: CGSize, container: CGSize,
                   safeInsets: EdgeInsets, bottomReserved: CGFloat) -> Bool {
        let start = dragStart ?? currentPoint(container: container,
                                              safeInsets: safeInsets,
                                              bottomReserved: bottomReserved)
        dragStart = nil
        isDragging = false
        let distance = hypot(translation.width, translation.height)
        if distance < 8 {
            point = start
            return true
        }
        point = MascotPlacement.snap(
            point: point ?? start, size: size, container: container,
            safeInsets: safeInsets, bottomReserved: bottomReserved,
            topReserved: MascotPlacement.agentTopReservedHeight)
        return false
    }
}
