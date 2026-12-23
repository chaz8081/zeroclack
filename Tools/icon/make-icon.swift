// Draws zclack's app icon, a keycap with a sound wave on it, and writes every macOS size.
// Usage: xcrun swift Tools/icon/make-icon.swift App/Assets.xcassets/AppIcon.appiconset
import AppKit

func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// Drawn on a 1024-unit canvas, origin at the bottom left. The body is Apple's macOS icon
/// shape: 824 units wide, centered, with a 185-unit corner radius.
func draw(in context: CGContext, pixels: Int) {
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    context.saveGState()
    context.addPath(rounded(body, 185))
    context.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [color(0x5B4FC9), color(0x2F2873)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    context.restoreGState()

    // The key: a darker skirt, and a pale face set slightly higher on it. At 16 pixels there is
    // room for the face only. The small sizes' edges sit on whole pixels, so they stay sharp.
    let tiny = pixels <= 16
    if !tiny {
        context.setFillColor(color(0xB9B4EE))
        context.addPath(rounded(CGRect(x: 232, y: 208, width: 560, height: 584), 118))
        context.fillPath()
    }
    context.setFillColor(color(0xF6F5FF))
    context.addPath(rounded(tiny ? CGRect(x: 192, y: 192, width: 640, height: 640)
                                 : CGRect(x: 262, y: 268, width: 500, height: 500), 96))
    context.fillPath()

    // Small sizes get three bars: five would blur together.
    let small = pixels <= 32
    let heights: [CGFloat] = tiny ? [256, 384, 256] : small ? [192, 320, 192] : [110, 220, 340, 200, 110]
    let width: CGFloat = tiny ? 128 : small ? 64 : 44
    let gap: CGFloat = small ? 64 : 34
    let middle: CGFloat = small ? 512 : 518
    let total = CGFloat(heights.count) * width + CGFloat(heights.count - 1) * gap
    context.setFillColor(color(0x4A3FB0))
    for (index, height) in heights.enumerated() {
        let x = 512 - total / 2 + CGFloat(index) * (width + gap)
        let radius = tiny ? 0 : width / 2
        context.addPath(rounded(CGRect(x: x, y: middle - height / 2, width: width, height: height), radius))
    }
    context.fillPath()
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <AppIcon.appiconset>\n".utf8))
    exit(1)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(in: context, pixels: pixels)
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: folder.appending(path: name))
        images.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: folder.appending(path: "Contents.json"))
print("wrote \(images.count) images to \(folder.path)")
