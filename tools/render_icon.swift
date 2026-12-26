#!/usr/bin/env swift
// render_icon.swift — 轻抖 LiteDouyin App Icon 原生绘制 (v1.3.1)
//
// 纯 Swift + Core Graphics + ImageIO，无第三方依赖，macOS 上直接运行：
//   swift tools/render_icon.swift [icon输出路径] [preview输出路径]
// 默认输出：
//   Sources/Assets.xcassets/AppIcon.appiconset/icon-1024.png (1024x1024, 无 alpha)
//   docs/preview.png (1600x1000 纯黑预览)
//
// 设计：纯黑背景 + 原创手绘贝塞尔八分音符轮廓（圆润音符头、微倾竖杆、
// 波浪旗帜，经典音符比例结构，不描摹任何官方商标路径），用多层原生
// 绘图做透明 Liquid Glass 玻璃质感。注意 SwiftUI `glassEffect` 是界面
// 运行时效果，不是静态图标生成 API；这里全部用 Core Graphics 渐变、
// 透明度、边缘高光、内部反射与色散偏移实现接近的视觉效果：
//   1. 色散边缘：轮廓外侧青（左下）/ 粉（右上）偏移半透明副本，
//      只露出细月牙边，表现为玻璃边缘的光线折射；
//   2. 透明主体：对角折射渐变（青 -> 冰白 -> 淡紫 -> 粉）低透明度
//      填充，纯黑背景透出，不是白色实心填充；
//   3. 内部体积：内缩轮廓的浅色渐变 + 底部积聚的深色折射，
//      给玻璃可见厚度；
//   4. 边缘厚度：沿轮廓的描边带裁剪后填入方向性渐变，左上亮
//      白青、右下转粉，内侧另有一道暗影带；
//   5. 镜面高光：旗帜/杆顶的宽幅柔和高光、杆身锐利反光条、
//      音符头小高光、头部下缘的粉色内部反射弧。
// 4096 超采样绘制后高质量降采样到 1024，抗锯齿且小尺寸仍可辨。

import CoreGraphics
import Foundation
import ImageIO

// MARK: - 小工具

struct RGBA {
    var r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat
    init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) {
        self.r = r / 255; self.g = g / 255; self.b = b / 255; self.a = a
    }
    var cgColor: CGColor {
        CGColor(red: r, green: g, blue: b, alpha: a)
    }
}

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

/// 无 alpha 通道的位图上下文（AppIcon 要求 1024 PNG 不带 alpha）。
func makeOpaqueContext(width: Int, height: Int) -> CGContext? {
    CGContext(data: nil, width: width, height: height,
              bitsPerComponent: 8, bytesPerRow: width * 4,
              space: srgb,
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
}

func makeGradient(_ stops: [(CGFloat, RGBA)]) -> CGGradient? {
    CGGradient(colorsSpace: srgb,
               colors: stops.map { $0.1.cgColor } as CFArray,
               locations: stops.map { $0.0 })
}

func writePNG(_ image: CGImage, to path: String) -> Bool {
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true)
    guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL, "public.png" as CFString, 1, nil) else {
        return false
    }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest)
}

// MARK: - 音符轮廓（单位坐标，y 向下，与设计稿一致）

/// 原创手绘八分音符单一闭合轮廓：旗帜波浪 -> 竖杆左缘 -> 圆润
/// 音符头 -> 竖杆右缘 -> 旗帜下缘。`scale` 为画布边长（像素）。
func notePath(scale s: CGFloat) -> CGPath {
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x * s, y: y * s)
    }
    let path = CGMutablePath()
    path.move(to: p(0.848, 0.398)) // 旗帜尖
    // 旗帜上缘：拱起的波浪收回杆顶
    path.addCurve(to: p(0.575, 0.232),
                  control1: p(0.808, 0.238), control2: p(0.648, 0.182))
    // 竖杆左缘：微倾斜向下
    path.addCurve(to: p(0.505, 0.620),
                  control1: p(0.548, 0.350), control2: p(0.522, 0.500))
    // 音符头上缘：圆润饱满的左肩
    path.addCurve(to: p(0.255, 0.690),
                  control1: p(0.430, 0.565), control2: p(0.295, 0.595))
    // 音符头下缘：饱满的底部弧线
    path.addCurve(to: p(0.575, 0.800),
                  control1: p(0.255, 0.795), control2: p(0.415, 0.870))
    // 头部右肩并入竖杆右缘
    path.addCurve(to: p(0.608, 0.660),
                  control1: p(0.600, 0.760), control2: p(0.605, 0.700))
    path.addCurve(to: p(0.644, 0.386),
                  control1: p(0.615, 0.550), control2: p(0.630, 0.450))
    // 旗帜下缘：凹弧回到旗帜尖，旗帜保持纤细
    path.addCurve(to: p(0.848, 0.398),
                  control1: p(0.712, 0.408), control2: p(0.798, 0.438))
    path.closeSubpath()
    return path
}

// MARK: - 玻璃层绘制

func renderIcon() -> CGImage? {
    let s = 4096 // 超采样画布
    let sf = CGFloat(s)
    guard let ctx = makeOpaqueContext(width: s, height: s) else { return nil }
    // 翻转 y 轴，使坐标与设计稿一致（原点左上，y 向下）
    ctx.translateBy(x: 0, y: sf)
    ctx.scaleBy(x: 1, y: -1)
    ctx.setAllowsAntialiasing(true)
    ctx.interpolationQuality = .high

    // 纯黑背景（只属于 App 图标，不随系统外观变化）
    ctx.setFillColor(RGBA(0, 0, 0).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: sf, height: sf))

    let note = notePath(scale: sf)

    // 1) 色散边缘：轮廓外侧的青/粉偏移副本，只露细月牙折射边。
    //    用 even-odd 裁剪到轮廓外部，避免盖住玻璃主体。
    for (dx, dy, color) in [(-26.0, 11.0, RGBA(0, 215, 240, 0.88)),
                            (26.0, -8.0, RGBA(255, 74, 140, 0.84))] {
        ctx.saveGState()
        ctx.addRect(CGRect(x: 0, y: 0, width: sf, height: sf))
        ctx.addPath(note)
        ctx.clip(using: .evenOdd)
        ctx.translateBy(x: CGFloat(dx), y: CGFloat(dy))
        ctx.setShadow(offset: .zero, blur: 14, color: color.cgColor)
        ctx.addPath(note)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // 以下玻璃层全部裁剪在轮廓内部
    ctx.saveGState()
    ctx.addPath(note)
    ctx.clip()

    // 2) 透明主体：对角折射渐变，低透明度透出纯黑背景。
    if let body = makeGradient([
        (0.00, RGBA(42, 192, 232, 0.12)),   // 青，左上
        (0.34, RGBA(118, 216, 242, 0.14)),  // 冰白
        (0.62, RGBA(214, 172, 228, 0.17)),  // 淡紫过渡
        (1.00, RGBA(252, 112, 178, 0.21)),  // 粉，右下
    ]) {
        ctx.drawLinearGradient(
            body,
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: sf, y: sf),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    // 3) 内部体积：内缩轮廓的浅色渐变，顶部更亮，给出玻璃厚度。
    ctx.saveGState()
    let centroid = CGPoint(x: 0.55 * sf, y: 0.52 * sf)
    ctx.translateBy(x: centroid.x, y: centroid.y)
    ctx.scaleBy(x: 0.93, y: 0.94)
    ctx.translateBy(x: -centroid.x, y: -centroid.y)
    ctx.addPath(note)
    ctx.clip()
    if let inner = makeGradient([
        (0.00, RGBA(225, 250, 255, 0.15)),
        (0.55, RGBA(170, 225, 245, 0.08)),
        (1.00, RGBA(250, 190, 215, 0.04)),
    ]) {
        ctx.drawLinearGradient(
            inner,
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: 0, y: sf),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    ctx.restoreGState()

    // 底部积聚折射：深蓝与粉在音符头/旗帜下缘沉淀。
    for (center, radius, color) in [
        (CGPoint(x: 0.42 * sf, y: 0.80 * sf), 0.30 * sf, RGBA(18, 115, 212, 0.30)),
        (CGPoint(x: 0.72 * sf, y: 0.82 * sf), 0.26 * sf, RGBA(222, 62, 132, 0.32)),
    ] {
        if let pool = makeGradient([(0, color), (1, RGBA(0, 0, 0, 0))]) {
            ctx.drawRadialGradient(
                pool, startCenter: center, startRadius: 0,
                endCenter: center, endRadius: radius,
                options: [.drawsAfterEndLocation])
        }
    }

    // 4) 边缘厚度：描边带裁剪 + 方向性渐变。
    //    先画内侧暗影带（厚度阴影），再画亮边（左上白青 -> 右下粉）。
    func strokeBand(lineWidth: CGFloat, gradient: CGGradient,
                    from: CGPoint, to: CGPoint) {
        ctx.saveGState()
        ctx.addPath(note)
        ctx.setLineWidth(lineWidth)
        ctx.setLineJoin(.round)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        ctx.drawLinearGradient(
            gradient, start: from, end: to,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
    if let shade = makeGradient([
        (0.00, RGBA(8, 26, 58, 0.0)),
        (1.00, RGBA(8, 26, 58, 0.42)),
    ]) {
        strokeBand(lineWidth: 0.018 * sf, gradient: shade,
                   from: CGPoint(x: 0, y: 0), to: CGPoint(x: sf, y: sf))
    }
    if let rim = makeGradient([
        (0.00, RGBA(245, 255, 255, 0.95)),
        (0.45, RGBA(170, 235, 250, 0.72)),
        (1.00, RGBA(255, 170, 205, 0.46)),
    ]) {
        strokeBand(lineWidth: 0.0095 * sf, gradient: rim,
                   from: CGPoint(x: 0, y: 0), to: CGPoint(x: sf, y: sf))
    }
    // 底部环境反射：最低边缘的粉色吻光。
    if let bounce = makeGradient([
        (0.00, RGBA(255, 120, 175, 0.0)),
        (1.00, RGBA(255, 120, 175, 0.52)),
    ]) {
        strokeBand(lineWidth: 0.0095 * sf, gradient: bounce,
                   from: CGPoint(x: 0, y: 0.55 * sf),
                   to: CGPoint(x: 0, y: sf))
    }

    // 5) 镜面高光：旗帜/杆顶宽幅柔和高光（旋转椭圆径向渐变）。
    ctx.saveGState()
    ctx.translateBy(x: 0.65 * sf, y: 0.21 * sf)
    ctx.rotate(by: -0.35)
    if let spec = makeGradient([
        (0.00, RGBA(222, 248, 255, 0.36)),
        (1.00, RGBA(222, 248, 255, 0.0)),
    ]) {
        ctx.scaleBy(x: 1, y: 0.55)
        ctx.drawRadialGradient(
            spec, startCenter: .zero, startRadius: 0,
            endCenter: .zero, endRadius: 0.24 * sf,
            options: [.drawsAfterEndLocation])
    }
    ctx.restoreGState()

    // 杆身锐利反光条：沿受光边缘的细长多边形，向下渐隐。
    ctx.saveGState()
    let streak = CGMutablePath()
    streak.move(to: CGPoint(x: 0.563 * sf, y: 0.268 * sf))
    streak.addLine(to: CGPoint(x: 0.576 * sf, y: 0.268 * sf))
    streak.addLine(to: CGPoint(x: 0.543 * sf, y: 0.548 * sf))
    streak.addLine(to: CGPoint(x: 0.536 * sf, y: 0.548 * sf))
    streak.closeSubpath()
    ctx.addPath(streak)
    ctx.clip()
    if let streakGrad = makeGradient([
        (0.00, RGBA(255, 255, 255, 0.46)),
        (1.00, RGBA(255, 255, 255, 0.16)),
    ]) {
        ctx.drawLinearGradient(
            streakGrad,
            start: CGPoint(x: 0, y: 0.25 * sf),
            end: CGPoint(x: 0, y: 0.56 * sf),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    ctx.restoreGState()

    // 音符头小高光：倾斜椭圆柔光。
    ctx.saveGState()
    ctx.translateBy(x: 0.380 * sf, y: 0.645 * sf)
    ctx.rotate(by: -17 * CGFloat.pi / 180)
    ctx.scaleBy(x: 1, y: 0.5)
    if let headHL = makeGradient([
        (0.00, RGBA(255, 255, 255, 0.28)),
        (1.00, RGBA(255, 255, 255, 0.0)),
    ]) {
        ctx.drawRadialGradient(
            headHL, startCenter: .zero, startRadius: 0,
            endCenter: .zero, endRadius: 0.075 * sf,
            options: [.drawsAfterEndLocation])
    }
    ctx.restoreGState()

    // 内部反射弧：沿音符头下缘内侧的粉色回光，提示内部深度。
    ctx.saveGState()
    ctx.translateBy(x: 0.428 * sf, y: 0.712 * sf)
    ctx.rotate(by: -17 * CGFloat.pi / 180)
    ctx.scaleBy(x: 1, y: 0.112 / 0.150)
    ctx.setStrokeColor(RGBA(255, 140, 190, 0.38).cgColor)
    ctx.setLineWidth(0.011 * sf * (0.150 / 0.112))
    ctx.setLineCap(.round)
    ctx.setShadow(offset: .zero, blur: 13,
                  color: RGBA(255, 140, 190, 0.35).cgColor)
    ctx.addArc(center: .zero, radius: 0.150 * sf,
               startAngle: 28 * CGFloat.pi / 180,
               endAngle: 124 * CGFloat.pi / 180,
               clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState() // 解除轮廓裁剪

    guard let big = ctx.makeImage() else { return nil }

    // 降采样到 1024（AppIcon 规范尺寸，无 alpha，系统自行裁圆角）
    guard let out = makeOpaqueContext(width: 1024, height: 1024) else {
        return nil
    }
    out.interpolationQuality = .high
    out.draw(big, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    return out.makeImage()
}

func renderPreview(icon: CGImage) -> CGImage? {
    let w = 1600, h = 1000, size = 760
    guard let ctx = makeOpaqueContext(width: w, height: h) else { return nil }
    ctx.setFillColor(RGBA(0, 0, 0).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let rect = CGRect(x: (w - size) / 2, y: (h - size) / 2,
                      width: size, height: size)
    // 以 iOS 图标圆角比例裁剪展示（仅预览，图标本身不带圆角）
    let rounded = CGPath(roundedRect: rect,
                         cornerWidth: CGFloat(size) * 0.225,
                         cornerHeight: CGFloat(size) * 0.225,
                         transform: nil)
    ctx.addPath(rounded)
    ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(icon, in: rect)
    return ctx.makeImage()
}

// MARK: - 入口

let args = CommandLine.arguments
let iconPath = args.count > 1
    ? args[1]
    : "Sources/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
let previewPath = args.count > 2 ? args[2] : "docs/preview.png"

guard let icon = renderIcon() else {
    FileHandle.standardError.write(Data("error: 图标渲染失败\n".utf8))
    exit(1)
}
guard writePNG(icon, to: iconPath) else {
    FileHandle.standardError.write(Data("error: 写入 \(iconPath) 失败\n".utf8))
    exit(1)
}
print("wrote \(iconPath)")

guard let preview = renderPreview(icon: icon),
      writePNG(preview, to: previewPath) else {
    FileHandle.standardError.write(Data("error: 预览渲染/写入失败\n".utf8))
    exit(1)
}
print("wrote \(previewPath)")
