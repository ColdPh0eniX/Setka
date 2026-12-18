import AppKit
import ImageIO

/// Коробка для переноса не-Sendable значений между потоками (владение передаётся целиком).
final class UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Кэш иконок приложений: фоновая растеризация под точный пиксельный размер.
@MainActor
final class IconCache {
    static let shared = IconCache()

    private let cache = NSCache<NSString, NSImage>()
    private var generation: UInt = 0
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .userInitiated
        return q
    }()

    private init() {
        cache.countLimit = 512
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    /// Размерные корзины кэша: иконка, закэшированная мелкой (мини-иконка
    /// в плитке группы), не должна растягиваться в большую (мыло).
    nonisolated private static let buckets: [CGFloat] = [32, 64, 128, 256]

    nonisolated static func bucket(for pixelSize: CGFloat) -> CGFloat {
        buckets.first { $0 >= pixelSize } ?? buckets.last!
    }

    /// Metadata access can block on a system privacy dialog. Use the same
    /// bounded queue as image loading, even when an icon may already be cached.
    func metadataKey(_ path: String, bucket: CGFloat,
                     read: @escaping @Sendable (String) -> String = IconCache.fingerprint) async -> String {
        await withCheckedContinuation { continuation in
            queue.addOperation {
                continuation.resume(returning: "\(path)|\(Int(bucket))|\(read(path))")
            }
        }
    }

    /// Иконка нужного размера; при промахе — фоновая загрузка и растеризация.
    /// Метаданные фактического значка меняют ключ даже при прежнем пути .app.
    nonisolated static func fingerprint(_ path: String) -> String {
        func stamp(_ url: URL) -> String {
            guard let a = try? FileManager.default.attributesOfItem(atPath: url.path) else { return "missing" }
            let modified = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(modified)|\(a[.size] ?? "")|\(a[.systemFileNumber] ?? "")"
        }
        let url = URL(fileURLWithPath: path)
        guard url.pathExtension.lowercased() == "app" else { return stamp(url) }
        let contents = url.appendingPathComponent("Contents")
        let plist = contents.appendingPathComponent("Info.plist")
        let resources = contents.appendingPathComponent("Resources")
        var result = stamp(url) + stamp(plist) + stamp(resources)
        if let data = try? Data(contentsOf: plist),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let name = dict["CFBundleIconFile"] as? String {
            result += stamp(resources.appendingPathComponent(name))
            if !name.lowercased().hasSuffix(".icns") {
                result += stamp(resources.appendingPathComponent(name + ".icns"))
            }
        }
        result += stamp(resources.appendingPathComponent("Assets.car"))
        return result
    }

    func icon(for path: String, pixelSize: CGFloat, customIconFile: String? = nil) async -> NSImage {
        let bucket = Self.bucket(for: pixelSize)
        // Кастомная иконка (DevApps) кэшируется по своему пути.
        let requestedGeneration = generation
        let key = await metadataKey(customIconFile ?? path, bucket: bucket) as NSString
        guard generation == requestedGeneration else {
            return await icon(for: path, pixelSize: pixelSize, customIconFile: customIconFile)
        }
        if let hit = cache.object(forKey: key) { return hit }
        let box = await withCheckedContinuation { (cont: CheckedContinuation<UncheckedSendableBox<NSImage>, Never>) in
            queue.addOperation {
                let raw: NSImage
                if let customIconFile, let custom = IconCache.customIcon(at: customIconFile, pixelSize: bucket) {
                    raw = custom
                } else {
                    raw = NSWorkspace.shared.icon(forFile: path)
                }
                let rendered = IconCache.rasterize(raw, size: bucket)
                cont.resume(returning: UncheckedSendableBox(rendered))
            }
        }
        guard requestedGeneration == generation else {
            return await icon(for: path, pixelSize: pixelSize, customIconFile: customIconFile)
        }
        cache.setObject(box.value, forKey: key, cost: Self.bitmapCost(box.value))
        return box.value
    }

    func invalidateAll() {
        generation &+= 1
        cache.removeAllObjects()
    }

    /// Декодируем пользовательский файл сразу в ограниченный thumbnail.
    /// Лимит относится к исходному файлу, пиксельный предел задаётся отдельно.
    nonisolated static func customIcon(at path: String, pixelSize: CGFloat) -> NSImage? {
        let url = URL(fileURLWithPath: path)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let bytes = attributes[.size] as? NSNumber,
              bytes.intValue <= 4 * 1024 * 1024,
              let source = CGImageSourceCreateWithURL(url as CFURL,
                  [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let size = Int(bucket(for: pixelSize))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return bitmapImage(image)
    }

    private nonisolated static func bitmapImage(_ cg: CGImage) -> NSImage {
        let rep = NSBitmapImageRep(cgImage: cg)
        rep.size = NSSize(width: cg.width, height: cg.height)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    nonisolated static func bitmapCost(_ image: NSImage) -> Int {
        image.representations.reduce(0) { total, rep in
            total + max(rep.pixelsWide, 0) * max(rep.pixelsHigh, 0) * 4
        }
    }

    /// Точный bitmap в пикселях; размер больше не зависит от backing scale.
    nonisolated static func rasterize(_ image: NSImage, size: CGFloat) -> NSImage {
        let pixels = Int(bucket(for: size))
        var rect = NSRect(x: 0, y: 0, width: pixels, height: pixels)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let context = CGContext(data: nil, width: pixels, height: pixels,
                  bitsPerComponent: 8, bytesPerRow: pixels * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return NSImage(size: NSSize(width: pixels, height: pixels))
        }
        context.interpolationQuality = .high
        let side = CGFloat(pixels)
        let scale = min(side / CGFloat(cg.width), side / CGFloat(cg.height))
        let width = CGFloat(cg.width) * scale
        let height = CGFloat(cg.height) * scale
        context.clear(CGRect(x: 0, y: 0, width: side, height: side))
        context.draw(cg, in: CGRect(x: (side - width) / 2, y: (side - height) / 2,
                                   width: width, height: height))
        guard let rendered = context.makeImage() else {
            return NSImage(size: NSSize(width: pixels, height: pixels))
        }
        return bitmapImage(rendered)
    }
}
