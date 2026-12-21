// Offscreen artwork. Finder supplies both draggable icons and their labels.
import AppKit
import CoreText

let args = CommandLine.arguments
let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

if args[1] == "resolve" {
    // The disk may mount with a different name. Resolve without UI or mounting other volumes.
    let alias = try Data(contentsOf: here.appendingPathComponent("alias"))
    var stale = false
    guard let data = CFURLCreateBookmarkDataFromAliasRecord(nil, alias as CFData),
          let url = try? URL(resolvingBookmarkData: data.takeRetainedValue() as Data,
                             options: [.withoutUI, .withoutMounting], relativeTo: nil,
                             bookmarkDataIsStale: &stale),
          url.resolvingSymlinksInPath().path == URL(fileURLWithPath: args[2]).resolvingSymlinksInPath().path
    else { stop("The image does not resolve its background.") }
    exit(0)
}

let resources = URL(fileURLWithPath: args[1]).appendingPathComponent("Contents/Resources")
let fontURL = resources.appendingPathComponent("Setka_SetkaApp.bundle/Resources/Fonts/Manrope-Variable.ttf")
guard CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil) else {
    stop("Missing Manrope font in application resources.")
}
let width = CGFloat(Int(args[4])!), height = CGFloat(Int(args[5])!)
let left = CGFloat(Int(args[6])!), right = CGFloat(Int(args[7])!)
let iconY = CGFloat(Int(args[8])!), icon = CGFloat(Int(args[9])!)
let middle = width / 2
let ink = color(0xF9F7F3), soft = color(0xCEC9D3)
let gold = color(0xE2C48F), lilac = color(0xCFA9FA), blue = color(0x89BAFB)

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func text(_ string: String, _ size: CGFloat, _ weight: Int, _ tint: NSColor,
          x: CGFloat, y: CGFloat, anchor: CGFloat = 0.5) {
    let descriptor = NSFontDescriptor(name: "Manrope", size: size)
        .addingAttributes([.variation: [0x77676874: weight]]) // wght
    let font = NSFont(descriptor: descriptor, size: size) ?? .systemFont(ofSize: size)
    let line = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: tint])
    let metrics = line.size()
    line.draw(at: NSPoint(x: (x - metrics.width * anchor).rounded(),
                          y: (height - y - metrics.height / 2).rounded()))
}

func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
    NSRect(x: x - w / 2, y: height - y - h / 2, width: w, height: h)
}

func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
    NSPoint(x: x, y: height - y)
}

func thread(_ tint: NSColor, _ direction: CGFloat) {
    let path = NSBezierPath()
    path.move(to: point(-4, 360 + direction * 13))
    path.curve(to: point(middle, 361), controlPoint1: point(133, 358 - direction * 22),
               controlPoint2: point(231, 366 - direction * 4))
    path.curve(to: point(width + 4, 360 - direction * 13),
               controlPoint1: point(449, 356 + direction * 4),
               controlPoint2: point(547, 364 + direction * 22))
    path.lineWidth = 1
    tint.withAlphaComponent(0.52).setStroke()
    path.stroke()
}

func render(scale: Int, preview: Bool = false) throws {
    let frame = NSRect(x: 0, y: 0, width: width, height: height)
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width) * scale,
            pixelsHigh: Int(height) * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    color(0x101014).setFill()
    frame.fill()
    for (x, tint) in [(left, lilac), (right, blue)] {
        let gradient = NSGradient(starting: tint.withAlphaComponent(0.14),
                                  ending: tint.withAlphaComponent(0))!
        gradient.draw(fromCenter: point(x, iconY), radius: 5,
                      toCenter: point(x, iconY), radius: 234, options: [.drawsBeforeStartingLocation])
    }

    text("Сетка / Setka", 34, 740, ink, x: middle, y: 36)
    text("Перетащи Сетку в «Программы»", 17, 560, soft, x: middle, y: 82)
    text("Drag Setka to Applications", 17, 560, soft, x: middle, y: 108)
    for (x, tint) in [(left, lilac), (right, blue)] {
        let rim = NSBezierPath(roundedRect: box(x, iconY + 15, 152, 172), xRadius: 35, yRadius: 35)
        tint.withAlphaComponent(0.055).setFill()
        rim.fill()
        tint.withAlphaComponent(0.26).setStroke()
        rim.stroke()
    }
    let path = NSBezierPath()
    path.move(to: point(304, iconY))
    path.line(to: point(376, iconY))
    path.move(to: point(361, iconY - 15))
    path.line(to: point(376, iconY))
    path.line(to: point(361, iconY + 15))
    path.lineWidth = 3
    path.lineJoinStyle = .round
    path.lineCapStyle = .round
    gold.setStroke()
    path.stroke()

    thread(gold, -1)
    thread(lilac, 1)
    text("Lana", 16, 720, gold, x: 32, y: 391, anchor: 0)
    text("Orchestra", 16, 720, lilac, x: 74, y: 391, anchor: 0)
    text("lanaorchestra.com", 13, 520, soft, x: 32, y: 414, anchor: 0)
    text("\(args[2])   ·   Beta \(args[3])", 15, 660, ink, x: width - 32, y: 391, anchor: 1)
    text("Apple Silicon   ·   macOS 26+", 13, 520, soft, x: width - 32, y: 414, anchor: 1)

    if preview {
        let source = resources.appendingPathComponent("Setka.icns").path
        let folder = "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/ApplicationsFolderIcon.icns"
        for (x, file, title) in [(left, source, "Сетка"), (right, folder, "Программы")] {
            guard let iconImage = NSImage(contentsOfFile: file) else { stop("Missing preview icon") }
            iconImage.draw(in: box(x, iconY, icon, icon), from: .zero, operation: .sourceOver, fraction: 1)
            text(title, 13, 580, ink, x: x, y: 299)
        }
    }

    NSGraphicsContext.restoreGraphicsState()
    image.size = frame.size
    let url = here.appendingPathComponent(preview ? "preview.png" : "background-\(scale).tiff")
    try image.representation(using: preview ? .png : .tiff, properties: [:])!.write(to: url)
}
try render(scale: 1)
try render(scale: 2)
if args.last == "preview" { try render(scale: 2, preview: true) }
