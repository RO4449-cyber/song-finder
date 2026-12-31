// Draws AppIcon.icns: sound bars inside a magnifying glass. Run: swift icon.swift
import AppKit

func draw(_ pixels: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, 1])! }
    func gradient(_ from: CGColor, _ to: CGColor) -> CGGradient { CGGradient(colorsSpace: space, colors: [from, to] as CFArray, locations: [0, 1])! }

    // Dark rounded tile, on Apple's 824-point icon grid
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.addPath(tile); c.clip()
    c.drawLinearGradient(gradient(color(0.20, 0.21, 0.25), color(0.08, 0.08, 0.10)),
                         start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    c.restoreGState()

    // Everything blue is drawn as one shape and filled with one gradient
    let center = CGPoint(x: 472, y: 552), shape = CGMutablePath()
    let ring = CGPath(ellipseIn: CGRect(x: center.x - 236, y: center.y - 236, width: 472, height: 472), transform: nil)
    shape.addPath(ring.copy(strokingWithWidth: 54, lineCap: .round, lineJoin: .round, miterLimit: 1))
    c.saveGState()
    c.addPath(shape); c.clip()
    let blue = gradient(color(0.36, 0.72, 1.0), color(0.10, 0.40, 0.98))
    func fill() { c.drawLinearGradient(blue, start: CGPoint(x: 300, y: 800), end: CGPoint(x: 720, y: 240), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
    fill(); c.restoreGState()

    let handle = CGMutablePath()
    handle.move(to: CGPoint(x: 652, y: 372)); handle.addLine(to: CGPoint(x: 762, y: 262))
    c.saveGState()
    c.addPath(handle.copy(strokingWithWidth: 84, lineCap: .round, lineJoin: .round, miterLimit: 1)); c.clip()
    fill(); c.restoreGState()

    // Sound bars
    c.setFillColor(color(1, 1, 1))
    for (i, height) in [96, 196, 276, 156, 76].enumerated() {
        let h = CGFloat(height), x = center.x + CGFloat(i - 2) * 66
        c.addPath(CGPath(roundedRect: CGRect(x: x - 18, y: center.y - h / 2, width: 36, height: h), cornerWidth: 18, cornerHeight: 18, transform: nil))
    }
    c.fillPath()
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let files = FileManager.default
let set = files.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? files.removeItem(at: set)
try files.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
try draw(256).write(to: URL(fileURLWithPath: "icon.png"))
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "AppIcon.icns"]
try tool.run(); tool.waitUntilExit()
try files.removeItem(at: set)
exit(tool.terminationStatus)
