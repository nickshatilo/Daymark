// Run with swift Tools/Icon.swift from the repository root.
import AppKit

func draw(size: Int, desktop: Bool) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
        bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }
    let g = context.cgContext
    let scale = CGFloat(size) / 1024
    g.scaleBy(x: scale, y: scale)
    if desktop {
        g.translateBy(x: 96, y: 96)
        g.scaleBy(x: 0.8125, y: 0.8125)
    }
    let box = NSBezierPath(
        roundedRect: NSRect(x: 0, y: 0, width: 1024, height: 1024), xRadius: desktop ? 220 : 0,
        yRadius: desktop ? 220 : 0)
    if desktop {
        g.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 28 * scale)
        NSColor.black.setFill()
        box.fill()
        g.setShadow(offset: .zero, blur: 0, color: nil)
    }
    NSGradient(
        starting: NSColor(srgbRed: 0.08, green: 0.26, blue: 0.85, alpha: 1),
        ending: NSColor(srgbRed: 0.13, green: 0.74, blue: 1, alpha: 1))!.draw(in: box, angle: 90)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 170, y: 175, width: 684, height: 644), xRadius: 100, yRadius: 100).fill()
    NSColor(srgbRed: 0.06, green: 0.38, blue: 0.94, alpha: 1).setFill()
    for x in [325, 699] {
        NSBezierPath(roundedRect: NSRect(x: x - 32, y: 710, width: 64, height: 160), xRadius: 32, yRadius: 32).fill()
    }
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 335, y: 465))
    path.line(to: NSPoint(x: 459, y: 344))
    path.line(to: NSPoint(x: 696, y: 596))
    path.lineJoinStyle = .round
    path.lineCapStyle = .round
    path.lineWidth = 94
    NSColor(srgbRed: 0.05, green: 0.42, blue: 0.94, alpha: 1).setStroke()
    path.stroke()
    context.flushGraphics()
    return bitmap.representation(using: .png, properties: [:])!
}

for platform in ["Mac", "Mobile"] {
    let base = URL(fileURLWithPath: "\(platform).xcassets")
    let folder = base.appending(path: "AppIcon.appiconset")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var images = [[String: String]]()
    for point in (platform == "Mac" ? [16, 32, 128, 256, 512] : [1024]) {
        for scale in (platform == "Mac" ? [1, 2] : [1]) {
            let filename = "icon-\(point)-\(scale).png"
            try draw(size: point * scale, desktop: platform == "Mac").write(to: folder.appending(path: filename))
            var row = [
                "filename": filename, "size": "\(point)x\(point)", "idiom": platform == "Mac" ? "mac" : "universal",
            ]
            if platform == "Mac" { row["scale"] = "\(scale)x" } else { row["platform"] = "ios" }
            images.append(row)
        }
    }
    var json: [String: Any] = ["info": ["version": 1, "author": "xcode"]]
    try JSONSerialization.data(withJSONObject: json).write(to: base.appending(path: "Contents.json"))
    json["images"] = images
    try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(
        to: folder.appending(path: "Contents.json"))
}
