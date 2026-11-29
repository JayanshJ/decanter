import AppKit
import DecanterCore

/// Draws the app icon in code: a glass decanter, part-filled with wine, on a deep wine-red tile.
@MainActor
enum IconRenderer {
    private static var cache: [Int: NSImage] = [:]

    static func image(size: Int) -> NSImage {
        if let c = cache[size] { return c }
        let rep = bitmap(pixels: size)
        let img = NSImage(size: NSSize(width: size, height: size))
        img.addRepresentation(rep)
        cache[size] = img
        return img
    }

    static func bitmap(pixels: Int) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        let s = CGFloat(pixels) / 1024
        cg.scaleBy(x: s, y: s)
        draw(in: cg)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Draws on a 1024 × 1024 canvas (origin bottom-left).
    /// `assets/icon.svg` in the repository repeats these shapes and numbers; change both together.
    static func draw(in cg: CGContext) {
        let space = CGColorSpaceCreateDeviceRGB()
        func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
            CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: a)
        }
        func gradient(_ stops: [(UInt32, CGFloat)]) -> CGGradient {
            CGGradient(colorsSpace: space, colors: stops.map { color($0.0, $0.1) } as CFArray, locations: nil)!
        }

        // Tile with the standard macOS icon margin.
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
        cg.addPath(tilePath)
        cg.setFillColor(color(0x4A0E2C))
        cg.fillPath()
        cg.restoreGState()

        cg.saveGState()
        cg.addPath(tilePath)
        cg.clip()
        cg.drawLinearGradient(gradient([(0xB23362, 1), (0x3D0A26, 1)]),
                              start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
        // Light from the top left, and a warm glow behind the glass.
        cg.drawRadialGradient(gradient([(0xFFFFFF, 0.20), (0xFFFFFF, 0)]),
                              startCenter: CGPoint(x: 300, y: 860), startRadius: 0,
                              endCenter: CGPoint(x: 300, y: 860), endRadius: 640, options: [])
        cg.drawRadialGradient(gradient([(0xFF8FB0, 0.30), (0xFF8FB0, 0)]),
                              startCenter: CGPoint(x: 512, y: 400), startRadius: 0,
                              endCenter: CGPoint(x: 512, y: 400), endRadius: 400, options: [])
        cg.restoreGState()

        // Decanter: a neck that opens into a slanted pouring mouth, shoulders that flare to a wide base.
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 598, y: 792))
        body.addCurve(to: CGPoint(x: 556, y: 640), control1: CGPoint(x: 574, y: 750), control2: CGPoint(x: 556, y: 700))
        body.addLine(to: CGPoint(x: 556, y: 590))
        body.addCurve(to: CGPoint(x: 790, y: 320), control1: CGPoint(x: 556, y: 480), control2: CGPoint(x: 790, y: 440))
        body.addCurve(to: CGPoint(x: 700, y: 216), control1: CGPoint(x: 790, y: 256), control2: CGPoint(x: 758, y: 216))
        body.addLine(to: CGPoint(x: 324, y: 216))
        body.addCurve(to: CGPoint(x: 234, y: 320), control1: CGPoint(x: 266, y: 216), control2: CGPoint(x: 234, y: 256))
        body.addCurve(to: CGPoint(x: 468, y: 590), control1: CGPoint(x: 234, y: 440), control2: CGPoint(x: 468, y: 480))
        body.addLine(to: CGPoint(x: 468, y: 640))
        body.addCurve(to: CGPoint(x: 426, y: 812), control1: CGPoint(x: 468, y: 700), control2: CGPoint(x: 450, y: 760))
        body.closeSubpath()

        // Glass.
        cg.saveGState()
        cg.addPath(body)
        cg.clip()
        cg.drawLinearGradient(gradient([(0xFFFFFF, 0.30), (0xFFFFFF, 0.10)]),
                              start: CGPoint(x: 234, y: 500), end: CGPoint(x: 790, y: 500), options: [])

        // Wine, with one slow wave on top.
        let wine = CGMutablePath()
        wine.move(to: CGPoint(x: 180, y: 150))
        wine.addLine(to: CGPoint(x: 180, y: 398))
        wine.addCurve(to: CGPoint(x: 512, y: 398), control1: CGPoint(x: 290, y: 438), control2: CGPoint(x: 402, y: 358))
        wine.addCurve(to: CGPoint(x: 844, y: 398), control1: CGPoint(x: 622, y: 438), control2: CGPoint(x: 734, y: 358))
        wine.addLine(to: CGPoint(x: 844, y: 150))
        wine.closeSubpath()
        cg.saveGState()
        cg.addPath(wine)
        cg.clip()
        cg.drawLinearGradient(gradient([(0xFF5C88, 1), (0xC2154A, 1)]),
                              start: CGPoint(x: 512, y: 430), end: CGPoint(x: 512, y: 216), options: [])
        cg.restoreGState()

        // The lit surface of the wine.
        let surface = CGMutablePath()
        surface.move(to: CGPoint(x: 180, y: 398))
        surface.addCurve(to: CGPoint(x: 512, y: 398), control1: CGPoint(x: 290, y: 438), control2: CGPoint(x: 402, y: 358))
        surface.addCurve(to: CGPoint(x: 844, y: 398), control1: CGPoint(x: 622, y: 438), control2: CGPoint(x: 734, y: 358))
        cg.addPath(surface)
        cg.setStrokeColor(color(0xFFD3DF, 0.85))
        cg.setLineWidth(14)
        cg.strokePath()
        cg.restoreGState()

        // Highlight inside the left shoulder.
        let streak = CGMutablePath()
        streak.move(to: CGPoint(x: 404, y: 446))
        streak.addCurve(to: CGPoint(x: 474, y: 510), control1: CGPoint(x: 420, y: 468), control2: CGPoint(x: 456, y: 484))
        cg.addPath(streak)
        cg.setStrokeColor(color(0xFFFFFF, 0.80))
        cg.setLineWidth(22)
        cg.setLineCap(.round)
        cg.strokePath()

        // Glass edge.
        cg.addPath(body)
        cg.setStrokeColor(color(0xFFFFFF, 0.96))
        cg.setLineWidth(26)
        cg.setLineJoin(.round)
        cg.strokePath()
    }

    /// Writes AppIcon.iconset/*.png into the folder (build.sh turns it into AppIcon.icns).
    static func writeIconSet(to folder: URL) -> Int32 {
        let set = folder.appendingPathComponent("AppIcon.iconset", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
            for base in [16, 32, 128, 256, 512] {
                for scale in [1, 2] {
                    let px = base * scale
                    let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                    guard let png = bitmap(pixels: px).representation(using: .png, properties: [:]) else { return 1 }
                    try png.write(to: set.appendingPathComponent(name))
                }
            }
            print(set.path)
            return 0
        } catch {
            FileHandle.standardError.write(Data("Could not write icons: \(error)\n".utf8))
            return 1
        }
    }
}
