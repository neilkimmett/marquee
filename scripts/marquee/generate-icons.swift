// Draws Marquee's icons and top shelf images into its asset catalog.
// usage: swift scripts/marquee/generate-icons.swift Marquee/Assets.xcassets
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])

/// The curtain: red velvet parted a sliver, warm light spilling through. On the Apple TV the light,
/// curtains and spill are separate layers, so the icon moves with the remote.
enum Layer { case light, curtains, spill, flat }

let rgb = CGColorSpaceCreateDeviceRGB()
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: locations)!
}

/// The same specks every time, so regenerating doesn't churn the images.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

func grain(_ ctx: CGContext, _ W: CGFloat, _ H: CGFloat, _ amount: CGFloat) {
    var rng = Seeded(state: 7)
    let size = max(1.2, min(W, H) / 640)
    for _ in 0..<Int(W * H / 40) {
        let x = CGFloat.random(in: 0..<W, using: &rng), y = CGFloat.random(in: 0..<H, using: &rng)
        let light = Bool.random(using: &rng)
        ctx.setFillColor(light ? color(1, 1, 1, amount) : color(0, 0, 0, amount * 1.4))
        ctx.fill(CGRect(x: x, y: y, width: size, height: size))
    }
}

func render(_ w: Int, _ h: Int, _ layer: Layer, to path: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let W = CGFloat(w), H = CGFloat(h)

    if layer == .light || layer == .flat {
        ctx.setFillColor(color(0.10, 0.02, 0.04))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.drawLinearGradient(gradient([color(1, 0.85, 0.55), color(1, 0.55, 0.2, 0.9), color(0.5, 0.1, 0.05, 0)], [0, 0.35, 1]),
                               start: CGPoint(x: W / 2, y: 0), end: CGPoint(x: W / 2, y: H), options: [])
    }

    if layer == .curtains || layer == .flat {
        // folds about as wide as on the square icon, however wide the canvas
        let side = W * 0.48
        let folds = max(4, Int((side / (H * 0.08)).rounded()))
        let w = side / CGFloat(folds)

        for left in [true, false] {
            for i in 0..<folds {
                let x0 = left ? CGFloat(i) * w : W - CGFloat(i + 1) * w
                // each fold swings out toward the floor, opening the gap at the bottom
                let pull = (left ? -1 : 1) * H * 0.05 * CGFloat(i + 1) / CGFloat(folds)
                let fold = CGMutablePath()
                fold.move(to: CGPoint(x: x0, y: H))
                fold.addLine(to: CGPoint(x: x0 + w, y: H))
                fold.addQuadCurve(to: CGPoint(x: x0 + w + pull, y: 0), control: CGPoint(x: x0 + w, y: H * 0.4))
                fold.addLine(to: CGPoint(x: x0 + pull, y: 0))
                fold.addQuadCurve(to: CGPoint(x: x0, y: H), control: CGPoint(x: x0, y: H * 0.4))

                ctx.saveGState()
                ctx.addPath(fold)
                ctx.clip()
                ctx.drawLinearGradient(gradient([color(0.22, 0.02, 0.06), color(0.62, 0.07, 0.14), color(0.30, 0.03, 0.08)], [0, 0.5, 1]),
                                       start: CGPoint(x: x0 - H * 0.03, y: 0), end: CGPoint(x: x0 + w + H * 0.03, y: 0),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                ctx.restoreGState()
            }
        }
    }

    if layer == .spill || layer == .flat {
        // light catching the inner edges of the curtains
        ctx.drawRadialGradient(gradient([color(1, 0.7, 0.35, 0.35), color(1, 0.6, 0.3, 0)], [0, 1]),
                               startCenter: CGPoint(x: W / 2, y: H * 0.1), startRadius: 0,
                               endCenter: CGPoint(x: W / 2, y: H * 0.1), endRadius: H * 0.5, options: [])
    }

    if layer == .flat || layer == .curtains {
        grain(ctx, W, H, 0.03)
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

let layers: [(String, Layer)] = [("Front", .spill), ("Middle", .curtains), ("Back", .light)]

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
