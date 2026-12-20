import AppKit
import CoreGraphics

// Scalable artwork in a 1024 × 1024 point canvas. Origin is top left.
func color(_ rgb: Int, _ alpha: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255.0,
            green: CGFloat((rgb >> 8) & 255) / 255.0,
            blue: CGFloat(rgb & 255) / 255.0, alpha: alpha)
}

func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height),
           cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func tile() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 512, y: 100))
    for i in 0..<4 {
        let rotation = CGAffineTransform(translationX: 512, y: 512)
            .rotated(by: CGFloat(i) * .pi / 2)
            .translatedBy(x: -512, y: -512)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x, y: y).applying(rotation)
        }
        path.addLine(to: point(627, 100))
        path.addCurve(to: point(861, 163), control1: point(755, 100), control2: point(813, 115))
        path.addCurve(to: point(924, 397), control1: point(909, 211), control2: point(924, 269))
        path.addLine(to: point(924, 512))
    }
    path.closeSubpath()
    return path
}

func render(size: Int) throws -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: scale, y: -scale)
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)
    context.setLineCap(.round)
    context.setLineJoin(.round)

    func gradient(_ path: CGPath, _ colors: [CGColor], _ a: CGPoint, _ b: CGPoint) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!,
                                   start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }
    func fill(_ path: CGPath, _ tint: CGColor) {
        context.addPath(path)
        context.setFillColor(tint)
        context.fillPath()
    }
    func stroke(_ path: CGPath, _ width: CGFloat, _ tint: CGColor) {
        context.addPath(path)
        context.setStrokeColor(tint)
        context.setLineWidth(width)
        context.strokePath()
    }
    func shadow(_ path: CGPath, _ dy: CGFloat, _ radius: CGFloat, _ tint: CGColor) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -dy * scale), blur: radius * scale, color: tint)
        fill(path, tint)
        context.restoreGState()
    }

    let base = tile()
    shadow(base, 15, 23, color(0x061432, 0.49))
    gradient(base, [color(0x28B4FF), color(0x176FF3), color(0x3734D7)], CGPoint(x: 245, y: 95), CGPoint(x: 748, y: 927))
    context.saveGState()
    context.addPath(base)
    context.clip()
    stroke(base, 11, color(0xFFFFFF, 0.15))
    context.restoreGState()

    let small = size <= 32
    let tiny = size == 16
    let rear = rect(287, 225, 524, 481, 81)
    let front = rect(213, 316, 524, 483, 81)
    shadow(rear, 12, 24, color(0x0C2B92, 0.54))
    gradient(rear, [color(0xD4F4FF), color(0x81BDFF)], CGPoint(x: 350, y: 225), CGPoint(x: 800, y: 682))
    shadow(front, 18, 30, color(0x00287D, 0.66))
    gradient(front, [color(0xFFFFFF), color(0xF0F5FF)], CGPoint(x: 487, y: 400), CGPoint(x: 487, y: 798))
    if !tiny {
        let dot: CGFloat = small ? 18 : 15
        for i in 0..<3 {
            let center: CGFloat = 269 + CGFloat(i) * (small ? 51 : 45)
            fill(CGPath(ellipseIn: CGRect(x: center - dot, y: 360 - dot, width: dot * 2, height: dot * 2), transform: nil),
                 color(0x317CF7))
        }
    }
    if !small {
        fill(rect(213, 399, 524, 11, 0), color(0xD9E8FF))
    }

    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: 475, y: tiny ? 403 : 480))
    arrow.addLine(to: CGPoint(x: 475, y: 632))
    arrow.move(to: CGPoint(x: 373, y: 541))
    arrow.addLine(to: CGPoint(x: 475, y: 643))
    arrow.addLine(to: CGPoint(x: 577, y: 541))
    let arrowShape = arrow.copy(strokingWithWidth: tiny ? 88 : (small ? 69 : 57), lineCap: .round, lineJoin: .round, miterLimit: 10)
    gradient(arrowShape, [color(0x1688F7), color(0x353EE2)], CGPoint(x: 450, y: 443), CGPoint(x: 500, y: 665))
    if !tiny {
        let tray = CGMutablePath()
        tray.move(to: CGPoint(x: 323, y: 657))
        tray.addLine(to: CGPoint(x: 323, y: 684))
        tray.addQuadCurve(to: CGPoint(x: 360, y: 721), control: CGPoint(x: 323, y: 721))
        tray.addLine(to: CGPoint(x: 590, y: 721))
        tray.addQuadCurve(to: CGPoint(x: 627, y: 684), control: CGPoint(x: 627, y: 721))
        tray.addLine(to: CGPoint(x: 627, y: 657))
        stroke(tray, small ? 53 : 46, color(0x3542DE))
    }
    let image = context.makeImage()!
    let bitmap = NSBitmapImageRep(cgImage: image)
    return bitmap.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: "AppIcon.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
for n in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let bytes = try render(size: n * scale)
        let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
        try bytes.write(to: root.appendingPathComponent(name))
        if scale == 1 && n == 256 { try bytes.write(to: URL(fileURLWithPath: "Preview.png")) }
    }
}
