// Draws Resources/AppIcon.icns: a dark graphite squircle with a thin-stroke Markdown mark.
// Run: swiftc -O scripts/make-icon.swift -o /tmp/make-icon && /tmp/make-icon && iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns
import AppKit

func draw(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
    }

    // Body on the macOS icon grid (824 pt inside 1024), with a soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: c(0x000000, 0.35))
    ctx.addPath(squircle); ctx.setFillColor(c(0x18191C)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(squircle); ctx.clip()
    let grad = CGGradient(colorsSpace: srgb, colors: [c(0x2D2F35), c(0x17181B)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Faint top sheen.
    let sheen = CGGradient(colorsSpace: srgb, colors: [c(0xFFFFFF, 0.07), c(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 600), options: [])
    ctx.restoreGState()
    // Hairline edge.
    ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 185, cornerHeight: 185, transform: nil))
    ctx.setStrokeColor(c(0xFFFFFF, 0.10)); ctx.setLineWidth(3); ctx.strokePath()

    // Markdown mark: rounded frame, M, and a down arrow in the accent color.
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    let frame = CGRect(x: 232, y: 352, width: 560, height: 320)
    ctx.addPath(CGPath(roundedRect: frame, cornerWidth: 56, cornerHeight: 56, transform: nil))
    ctx.setStrokeColor(c(0xC9CBD1, 0.55)); ctx.setLineWidth(22); ctx.strokePath()

    ctx.setStrokeColor(c(0xECEDF0)); ctx.setLineWidth(40)
    ctx.move(to: CGPoint(x: 316, y: 440))
    ctx.addLine(to: CGPoint(x: 316, y: 588))
    ctx.addLine(to: CGPoint(x: 390, y: 506))
    ctx.addLine(to: CGPoint(x: 464, y: 588))
    ctx.addLine(to: CGPoint(x: 464, y: 440))
    ctx.strokePath()

    ctx.setStrokeColor(c(0x4C9BFF)); ctx.setLineWidth(40)
    ctx.move(to: CGPoint(x: 646, y: 588)); ctx.addLine(to: CGPoint(x: 646, y: 452)); ctx.strokePath()
    ctx.move(to: CGPoint(x: 590, y: 506)); ctx.addLine(to: CGPoint(x: 646, y: 446)); ctx.addLine(to: CGPoint(x: 702, y: 506)); ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: out)
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
