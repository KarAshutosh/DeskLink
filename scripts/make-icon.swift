// Draws DeskLink's app icon and writes Resources/AppIcon.icns (and a 1024 px preview PNG).
//
//   swift scripts/make-icon.swift            (run from the repository root; build-app.sh does this
//                                             when Resources/AppIcon.icns is missing)
//
// The design: a macOS-style rounded square with a deep indigo-to-teal gradient, two remote desktop
// screens (one behind the other) joined by a link, and a terminal prompt on the front screen.
// Everything is drawn with Core Graphics; no symbol fonts or third-party artwork.
import AppKit
import CoreGraphics
import Foundation

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let outDir = root.appendingPathComponent("Resources", isDirectory: true)
try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

/// Renders the icon at `px` pixels square. Coordinates are designed on a 1024 canvas (origin bottom-left).
func render(_ px: Int) -> CGImage {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px) / 1024
    ctx.scaleBy(x: s, y: s)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Body: Apple's icon grid puts an 824 pt rounded square in the 1024 canvas, with a soft shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(bodyPath); ctx.setFillColor(color(0x2B2F8F)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(bodyPath); ctx.clip()
    let bg = CGGradient(colorsSpace: cs, colors: [color(0x3B2D9E), color(0x2C5BD6), color(0x19B7C8)] as CFArray,
                        locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 160, y: 940), end: CGPoint(x: 880, y: 90), options: [])
    // A gentle highlight across the top.
    let hl = CGGradient(colorsSpace: cs, colors: [color(0xFFFFFF, 0.20), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(hl, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
    ctx.restoreGState()

    // Everything below is shifted down a little so the group sits in the optical centre.
    ctx.translateBy(x: 6, y: -34)

    // A screen: rounded frame, dark glass, and a small stand.
    func screen(_ r: CGRect, frame: CGColor, glass: CGColor, standAlpha: CGFloat) {
        let framePath = CGPath(roundedRect: r, cornerWidth: 34, cornerHeight: 34, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: color(0x0B1040, 0.45))
        ctx.addPath(framePath); ctx.setFillColor(frame); ctx.fillPath()
        ctx.restoreGState()
        let inner = r.insetBy(dx: 20, dy: 20)
        ctx.addPath(CGPath(roundedRect: inner, cornerWidth: 18, cornerHeight: 18, transform: nil))
        ctx.setFillColor(glass); ctx.fillPath()
        // Stand.
        let neck = CGRect(x: r.midX - 22, y: r.minY - 46, width: 44, height: 50)
        let foot = CGRect(x: r.midX - 86, y: r.minY - 62, width: 172, height: 22)
        ctx.setFillColor(color(0xFFFFFF, standAlpha))
        ctx.fill(neck)
        ctx.addPath(CGPath(roundedRect: foot, cornerWidth: 11, cornerHeight: 11, transform: nil)); ctx.fillPath()
    }

    // Back screen (upper right), slightly translucent.
    let back = CGRect(x: 446, y: 470, width: 368, height: 268)
    screen(back, frame: color(0xFFFFFF, 0.55), glass: color(0x101A4A, 0.55), standAlpha: 0.45)

    // Front screen (lower left), solid, with a terminal prompt.
    let front = CGRect(x: 196, y: 322, width: 452, height: 330)
    screen(front, frame: color(0xFFFFFF), glass: color(0x0E1433), standAlpha: 0.95)
    let glass = front.insetBy(dx: 20, dy: 20)
    // ">" chevron and "_" cursor, drawn as strokes so they're crisp at every size.
    ctx.setStrokeColor(color(0x5EF2C4)); ctx.setLineWidth(30); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    let cx = glass.minX + 70, cy = glass.midY + 6
    ctx.move(to: CGPoint(x: cx, y: cy + 54)); ctx.addLine(to: CGPoint(x: cx + 62, y: cy)); ctx.addLine(to: CGPoint(x: cx, y: cy - 54))
    ctx.strokePath()
    ctx.setFillColor(color(0x5EF2C4))
    ctx.addPath(CGPath(roundedRect: CGRect(x: cx + 104, y: cy - 62, width: 118, height: 28), cornerWidth: 14, cornerHeight: 14, transform: nil))
    ctx.fillPath()

    // The link between the two screens: a dashed arc with end dots.
    ctx.saveGState()
    ctx.setStrokeColor(color(0xFFFFFF, 0.9)); ctx.setLineWidth(16); ctx.setLineCap(.round)
    ctx.setLineDash(phase: 0, lengths: [2, 30])
    let a = CGPoint(x: 330, y: 652), b = CGPoint(x: 690, y: 738)   // top edges of the two screens
    ctx.move(to: a)
    ctx.addCurve(to: b, control1: CGPoint(x: 360, y: 880), control2: CGPoint(x: 640, y: 930))
    ctx.strokePath()
    ctx.restoreGState()
    for p in [a, b] {
        ctx.setFillColor(color(0xFFFFFF)); ctx.fillEllipse(in: CGRect(x: p.x - 20, y: p.y - 20, width: 40, height: 40))
        ctx.setFillColor(color(0x19B7C8)); ctx.fillEllipse(in: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18))
    }

    return ctx.makeImage()!
}

func png(_ img: CGImage, _ url: URL) {
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

// iconset → icns
let iconset = fm.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset", isDirectory: true)
try? fm.removeItem(at: iconset)
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for (pt, scales) in [(16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2])] {
    for sc in scales {
        let name = sc == 1 ? "icon_\(pt)x\(pt).png" : "icon_\(pt)x\(pt)@2x.png"
        png(render(pt * sc), iconset.appendingPathComponent(name))
    }
}
png(render(1024), outDir.appendingPathComponent("AppIcon-1024.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", outDir.appendingPathComponent("AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
try? fm.removeItem(at: iconset)
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed (\(p.terminationStatus))")
exit(p.terminationStatus)
