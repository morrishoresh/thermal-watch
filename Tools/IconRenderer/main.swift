import AppKit

// Usage:
//   icon-renderer appicon <output.iconset>
//   icon-renderer preview <output-dir>   (1024px PNG, for review)
//
// A thermometer with red mercury on a dark tile, beside a frequency line that drops where the heat cuts it.

func renderPNG(pixels: Int, to url: URL, draw: () -> Void) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func drawAppIcon(side: CGFloat) {
    let scale = NSAffineTransform()
    scale.scale(by: side / 1024)
    scale.concat()

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: rgb(0.07, 0.08, 0.14), ending: rgb(0.20, 0.23, 0.36))?.draw(in: tile, angle: 90)

    NSGraphicsContext.saveGraphicsState()
    tile.addClip()

    // Soft light from the top-left.
    NSGradient(starting: NSColor(white: 1, alpha: 0.16), ending: NSColor(white: 1, alpha: 0))?
        .draw(fromCenter: NSPoint(x: 260, y: 860), radius: 0, toCenter: NSPoint(x: 260, y: 860), radius: 640, options: [])

    // Frequency line: high, cut down while hot, recovering.
    let line = NSBezierPath()
    line.move(to: NSPoint(x: 120, y: 690))
    for point in [(250, 690), (285, 470), (420, 470), (455, 690), (904, 690)] {
        line.line(to: NSPoint(x: point.0, y: point.1))
    }
    line.lineWidth = 30
    line.lineJoinStyle = .round
    line.lineCapStyle = .round
    rgb(0.20, 0.55, 0.93, 0.85).setStroke()
    line.stroke()

    // Thermometer: glass outline (stroke, then fill over its inner half) and red mercury.
    let tube = NSBezierPath(roundedRect: NSRect(x: 602, y: 330, width: 140, height: 470), xRadius: 70, yRadius: 70)
    let bulb = NSBezierPath(ovalIn: NSRect(x: 547, y: 190, width: 250, height: 250))
    NSColor.white.setStroke()
    for path in [tube, bulb] {
        path.lineWidth = 44
        path.stroke()
    }
    rgb(0.12, 0.13, 0.21).setFill()
    tube.fill()
    bulb.fill()

    let mercury = NSBezierPath(ovalIn: NSRect(x: 587, y: 230, width: 170, height: 170))
    mercury.append(NSBezierPath(roundedRect: NSRect(x: 639, y: 300, width: 66, height: 400), xRadius: 33, yRadius: 33))
    NSGradient(starting: rgb(0.80, 0.12, 0.13), ending: rgb(1.0, 0.40, 0.36))?.draw(in: mercury, angle: 90)

    NSGraphicsContext.restoreGraphicsState()
}

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write("usage: icon-renderer appicon|preview <output>\n".data(using: .utf8)!)
    exit(2)
}
let out = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

switch args[1] {
case "appicon":
    for points in [16, 32, 128, 256, 512] {
        for factor in [1, 2] {
            let pixels = points * factor
            let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
            try renderPNG(pixels: pixels, to: out.appendingPathComponent(name)) { drawAppIcon(side: CGFloat(pixels)) }
        }
    }
case "preview":
    try renderPNG(pixels: 1024, to: out.appendingPathComponent("appicon.png")) { drawAppIcon(side: 1024) }
default:
    exit(2)
}
