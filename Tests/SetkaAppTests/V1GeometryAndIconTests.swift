import Testing
import AppKit
import ImageIO
@testable import SetkaApp

@Suite("V1: чистая геометрия и ограниченные растры")
struct V1GeometryAndIconTests {
    @Test("Края доступны вне ячеек, центр и чужая область не перелистывают")
    func reachableEdges() {
        var metrics = GridMetrics()
        metrics.frame = CGRect(x: 100, y: 50, width: 1000, height: 600)
        metrics.columns = 7
        metrics.rows = 5
        let left = CGPoint(x: 110, y: 200)
        let right = CGPoint(x: 1090, y: 200)
        #expect(metrics.indexAt(left) == nil)
        #expect(metrics.indexAt(right) == nil)
        #expect(metrics.edgeDirection(at: left) == -1)
        #expect(metrics.edgeDirection(at: right) == 1)
        #expect(metrics.edgeDirection(at: CGPoint(x: 600, y: 200)) == nil)
        #expect(metrics.edgeDirection(at: CGPoint(x: 110, y: 900)) == nil)
        metrics.insetRatio = 0
        #expect(metrics.edgeDirection(at: left) == nil)
    }

    private func image(size: Int) -> NSImage {
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return NSImage(cgImage: context.makeImage()!, size: NSSize(width: size, height: size))
    }

    @Test("Bitmap имеет точные пиксели и ограниченную стоимость независимо от Retina")
    func boundedBitmap() {
        let source = image(size: 1024)
        for size in [32, 64, 128, 256, 4096] {
            let expected = min(size, 256)
            let result = IconCache.rasterize(source, size: CGFloat(size))
            #expect(result.representations.count == 1)
            #expect(result.representations.first?.pixelsWide == expected)
            #expect(result.representations.first?.pixelsHigh == expected)
            #expect(IconCache.bitmapCost(result) == expected * expected * 4)
        }
    }

    @Test("PNG декодируется в thumbnail, oversized и битый файл не декодируются")
    func customThumbnail() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("setka-v1-icons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = directory.appendingPathComponent("icon.png")
        var rect = NSRect(x: 0, y: 0, width: 1024, height: 1024)
        let cg = image(size: 1024).cgImage(forProposedRect: &rect, context: nil, hints: nil)!
        let destination = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, cg, nil)
        #expect(CGImageDestinationFinalize(destination))
        let thumbnail = try #require(IconCache.customIcon(at: png.path, pixelSize: 64))
        #expect(thumbnail.representations.first?.pixelsWide == 64)
        let large = directory.appendingPathComponent("too-large.png")
        try Data(repeating: 0, count: 4 * 1024 * 1024 + 1).write(to: large)
        #expect(IconCache.customIcon(at: large.path, pixelSize: 64) == nil)
        let broken = directory.appendingPathComponent("broken.png")
        try Data("bad png".utf8).write(to: broken)
        #expect(IconCache.customIcon(at: broken.path, pixelSize: 64) == nil)
    }
}


extension V1GeometryAndIconTests {
    @Test("Прямоугольный значок 2:1 сохраняет пропорции и прозрачные поля")
    func rectangularIconUsesTransparentAspectFit() throws {
        let context = CGContext(data: nil, width: 128, height: 64, bitsPerComponent: 8,
            bytesPerRow: 128 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    components: [1, 0, 0.5, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 64))
        let source = NSImage(cgImage: context.makeImage()!, size: NSSize(width: 128, height: 64))
        let icon = IconCache.rasterize(source, size: 64)
        let bitmap = try #require(icon.representations.first as? NSBitmapImageRep)
        #expect(bitmap.pixelsWide == 64)
        #expect(bitmap.pixelsHigh == 64)
        #expect(IconCache.bitmapCost(icon) == 64 * 64 * 4)
        // getPixel проверяет исходные sRGB samples. NSColor.colorAt может
        // применять HDR/display mapping даже к исходному bitmap.
        func pixel(_ x: Int, _ y: Int) -> [Int] {
            var rgba = [Int](repeating: 0, count: bitmap.samplesPerPixel)
            bitmap.getPixel(&rgba, atX: x, y: y)
            return rgba
        }
        #expect(pixel(32, 8) == [0, 0, 0, 0])
        #expect(pixel(32, 56) == [0, 0, 0, 0])
        #expect(pixel(32, 32) == [255, 0, 128, 255])
    }
}

@Test("Cached icon metadata is never read on the UI thread")
@MainActor
func iconMetadataRunsOffMainThread() async {
    let key = await IconCache.shared.metadataKey("/example.png", bucket: 64) { _ in
        Thread.isMainThread ? "blocked-main" : "worker"
    }
    #expect(key == "/example.png|64|worker")
}
