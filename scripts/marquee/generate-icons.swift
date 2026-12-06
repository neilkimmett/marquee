// Draws Marquee's icons and top shelf images into its asset catalog.
// usage: swift scripts/marquee/generate-icons.swift Marquee/Assets.xcassets
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])

enum Layer { case back, bulbs, word, flat }

func render(_ w: Int, _ h: Int, _ layer: Layer, to path: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let W = CGFloat(w), H = CGFloat(h)
    // a square canvas sizes the sign by width, so the word fits
    let unit = W == H ? W / 400 : H / 240

    if layer == .back || layer == .flat {
        let colors = [NSColor(red: 0.36, green: 0.09, blue: 0.16, alpha: 1).cgColor, NSColor(red: 0.07, green: 0.03, blue: 0.08, alpha: 1).cgColor]
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(gradient, startCenter: CGPoint(x: W / 2, y: H * 0.55), startRadius: 0,
                               endCenter: CGPoint(x: W / 2, y: H * 0.55), endRadius: max(W, H) * 0.62, options: [.drawsAfterEndLocation])
    }

    // the sign: centered, same proportions whatever the canvas
    let signW = min(W * 0.8, 320 * unit), signH = 132 * unit
    let sign = CGRect(x: (W - signW) / 2, y: (H - signH) / 2, width: signW, height: signH)

    if layer == .bulbs || layer == .flat {
        let bulb = 5.2 * unit
        let across = 15, down = 6
        var points: [CGPoint] = []
        for i in 0...across {
            let x = sign.minX + sign.width * CGFloat(i) / CGFloat(across)
            points.append(CGPoint(x: x, y: sign.minY)); points.append(CGPoint(x: x, y: sign.maxY))
        }
        for j in 1..<down {
            let y = sign.minY + sign.height * CGFloat(j) / CGFloat(down)
            points.append(CGPoint(x: sign.minX, y: y)); points.append(CGPoint(x: sign.maxX, y: y))
        }
        for p in points {
            ctx.setShadow(offset: .zero, blur: 9 * unit, color: NSColor(red: 1, green: 0.72, blue: 0.2, alpha: 0.95).cgColor)
            ctx.setFillColor(NSColor(red: 1, green: 0.86, blue: 0.5, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - bulb, y: p.y - bulb, width: bulb * 2, height: bulb * 2))
        }
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
    }

    if layer == .word || layer == .flat {
        let base = NSFont.systemFont(ofSize: 50 * unit, weight: .heavy)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 50 * unit) } ?? base
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 6 * unit
        shadow.shadowOffset = NSSize(width: 0, height: -2 * unit)
        let text = NSAttributedString(string: "Marquee", attributes: [
            .font: font, .foregroundColor: NSColor.white, .kern: -0.5 * unit, .shadow: shadow,
        ])
        let size = text.size()
        text.draw(at: CGPoint(x: (W - size.width) / 2, y: (H - size.height) / 2))
    }

    NSGraphicsContext.restoreGraphicsState()
    let url = out.appendingPathComponent(path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

func write(_ json: String, _ path: String) {
    let url = out.appendingPathComponent(path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! json.write(to: url, atomically: true, encoding: .utf8)
}

let info = #""info" : { "author" : "xcode", "version" : 1 }"#
let brand = "App Icon & Top Shelf Image.brandassets"

write("{\n  \(info)\n}\n", "Contents.json")

write("""
{
  "colors" : [
    { "color" : { "color-space" : "srgb", "components" : { "alpha" : "1.000", "blue" : "0.240", "green" : "0.780", "red" : "1.000" } }, "idiom" : "universal" }
  ],
  \(info)
}

""", "AccentColor.colorset/Contents.json")

write("""
{
  "assets" : [
    { "filename" : "App Icon - App Store.imagestack", "idiom" : "tv", "role" : "primary-app-icon", "size" : "1280x768" },
    { "filename" : "App Icon.imagestack", "idiom" : "tv", "role" : "primary-app-icon", "size" : "400x240" },
    { "filename" : "Top Shelf Image Wide.imageset", "idiom" : "tv", "role" : "top-shelf-image-wide", "size" : "2320x720" },
    { "filename" : "Top Shelf Image.imageset", "idiom" : "tv", "role" : "top-shelf-image", "size" : "1920x720" }
  ],
  \(info)
}

""", "\(brand)/Contents.json")

let layers: [(String, Layer)] = [("Front", .word), ("Middle", .bulbs), ("Back", .back)]

for (stack, sizes) in [("App Icon", [(400, 240, "1x"), (800, 480, "2x")]), ("App Icon - App Store", [(1280, 768, "1x")])] {
    let list = layers.map { #"    { "filename" : "\#($0.0).imagestacklayer" }"# }.joined(separator: ",\n")
    write("{\n  \(info),\n  \"layers\" : [\n\(list)\n  ]\n}\n", "\(brand)/\(stack).imagestack/Contents.json")

    for (name, layer) in layers {
        let dir = "\(brand)/\(stack).imagestack/\(name).imagestacklayer"
        write("{\n  \(info)\n}\n", "\(dir)/Contents.json")

        var images: [String] = []
        for (w, h, scale) in sizes {
            let file = "\(name.lowercased())@\(scale).png"
            render(w, h, layer, to: "\(dir)/Content.imageset/\(file)")
            images.append(#"    { "filename" : "\#(file)", "idiom" : "tv", "scale" : "\#(scale)" }"#)
        }
        write("{\n  \"images\" : [\n\(images.joined(separator: ",\n"))\n  ],\n  \(info)\n}\n", "\(dir)/Content.imageset/Contents.json")
    }
}

for (set, w, h) in [("Top Shelf Image", 1920, 720), ("Top Shelf Image Wide", 2320, 720)] {
    render(w, h, .flat, to: "\(brand)/\(set).imageset/shelf@1x.png")
    render(w * 2, h * 2, .flat, to: "\(brand)/\(set).imageset/shelf@2x.png")
    write("""
    {
      "images" : [
        { "filename" : "shelf@1x.png", "idiom" : "tv", "scale" : "1x" },
        { "filename" : "shelf@2x.png", "idiom" : "tv", "scale" : "2x" }
      ],
      \(info)
    }

    """, "\(brand)/\(set).imageset/Contents.json")
}

// iPhone and iPad: one square image, the system masks the corners
render(1024, 1024, .flat, to: "AppIcon.appiconset/icon-1024.png")
write("""
{
  "images" : [
    { "filename" : "icon-1024.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
  ],
  \(info)
}

""", "AppIcon.appiconset/Contents.json")
