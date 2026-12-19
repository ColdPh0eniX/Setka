import AppKit
import SwiftUI
import Testing
@testable import SetkaApp

@Suite("Empty workshop shelf")
@MainActor struct EmptyShelfTests {
    @Test func promptIsCenteredAndClearsCornerButtons() throws {
        FontLoader.registerBundledFonts()
        for theme in [Theme.orchestra, .graphite] {
            for width in [1280, 512] {
                let content = WorkshopShelfContent(items: [], iconSize: 56, loadsRuntimeFacts: false)
                    .environment(\.setkaPalette, theme)
                    .environment(\.colorScheme, .dark)
                    .frame(width: CGFloat(width))
                let renderer = ImageRenderer(content: content)
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                #expect(image.width == width * 2)
                let standardHeight = Int(EmptyWorkshopShelf.standardHeight * 2)
                if width == 1280 {
                    #expect(image.height == standardHeight)
                } else {
                    // With only 360 points between the corner insets the button moves below the text.
                    #expect(image.height > standardHeight)
                    #expect(image.height < 360)
                }

                let bitmap = NSBitmapImageRep(cgImage: image)
                let row = image.height / 2
                func occupied(_ x: Int) -> Bool {
                    (bitmap.colorAt(x: x, y: row)?.alphaComponent ?? 0) > 0.9
                }
                let span = 0..<image.width
                let first = try #require(span.first(where: occupied))
                let last = try #require(span.last(where: occupied))
                #expect(first >= 76 * 2 - 1)
                #expect(abs(first - (image.width - 1 - last)) <= 2)
                if width == 1280 {
                    #expect(first > 150 * 2)
                    #expect(last - first > 500 * 2)
                    if let file = ProcessInfo.processInfo.environment["SETKA_UI_SNAPSHOT_PATH"] {
                        let folder = URL(fileURLWithPath: file).deletingLastPathComponent()
                        let name = theme == .orchestra ? "empty-shelf.png" : "empty-graphite.png"
                        let data = try #require(bitmap.representation(using: .png, properties: [:]))
                        try data.write(to: folder.appendingPathComponent(name))
                    }
                }
            }
        }
    }
}
