import AppKit

private func icon(_ size: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    func color(_ hex: Int, _ opacity: CGFloat = 1) -> CGColor {
        CGColor(
            srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255,
            alpha: opacity)
    }
    func surface(_ rect: CGRect, _ r: CGFloat, _ colors: [CGColor], _ shadow: CGFloat) {
        let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -15), blur: 28, color: color(0x162759, shadow))
        c.setFillColor(colors[0])
        c.addPath(path)
        c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(path)
        c.clip()
        c.drawLinearGradient(
            CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!,
            start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
        c.addPath(path)
        c.setStrokeColor(color(0xffffff, 0.45))
        c.setLineWidth(9)
        c.strokePath()
        c.restoreGState()
    }
    surface(
        CGRect(x: 100, y: 100, width: 824, height: 824), 188, [color(0x62e9f7), color(0x2578fa), color(0x3431bf)], 0.26)
    c.saveGState()
    c.translateBy(x: 458, y: 544)
    c.rotate(by: 0.21)
    surface(
        CGRect(x: -202, y: -246, width: 404, height: 492), 72, [color(0xb9fffc), color(0x49d9ef), color(0x4267ef)], 0.34
    )
    c.restoreGState()
    c.translateBy(x: 565, y: 474)
    c.rotate(by: -0.106)
    surface(
        CGRect(x: -209, y: -238, width: 418, height: 476), 76, [color(0xffffff), color(0xecf8ff), color(0xbbdcff)], 0.35
    )
    c.setLineCap(.round)
    c.setLineWidth(33)
    for (i, length) in [206, 237, 143].enumerated() {
        let y = 83 - CGFloat(i) * 84
        c.setStrokeColor(color(0x2864de, CGFloat(10 - i) / 10))
        c.move(to: CGPoint(x: -118, y: y))
        c.addLine(to: CGPoint(x: CGFloat(length - 118), y: y))
        c.strokePath()
    }
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for n in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
        try icon(n * scale).write(to: directory.appendingPathComponent(name))
    }
}
