import AppKit
import SwiftUI
import Testing
@testable import SetkaApp
import SetkaCore

@Suite("Workshop isolated rendering")
struct WorkshopSnapshotTests {
    @Test @MainActor func renderSyntheticShelfWithoutRuntime() throws {
        FontLoader.registerBundledFonts()
        let entries = [
            AppItem(path: "/synthetic/delo-release.app", name: "Дело", bundleID: nil, appID: "delo", stage: "release"),
            AppItem(path: "/synthetic/delo-beta.app", name: "Дело · пробная", bundleID: nil, appID: "delo", stage: "beta"),
            AppItem(path: "/synthetic/delo-dev.app", name: "Дело · разработка", bundleID: nil, appID: "delo", stage: "dev"),
            AppItem(path: "/synthetic/delo-alpha.app", name: "Дело · ранняя", bundleID: nil, appID: "delo", stage: "alpha"),
            AppItem(path: "/synthetic/pisar.app", name: "Писарь", bundleID: nil),
            AppItem(path: "/synthetic/obereg.app", name: "Оберег", bundleID: nil, stage: "rc")
        ]
        let side = ResponsiveIconLayout.side(viewport: CGSize(width: 1280, height: 720),
                                             configured: 96, columns: 7, rows: 5, hasShelf: true)
        #expect(side < 45)
        #expect(side > 30)
        // Native ScrollView does not render its content in ImageRenderer on this OS.
        // Render the SAME row directly, plus a synthetic grid context at the shared cap.
        let content = VStack(spacing: 0) {
            Text("Сетка · учебная композиция 1280×720").font(.ui(15, .medium))
                .foregroundStyle(Theme.textDim).padding(.top, 32).padding(.bottom, 24)
            VStack(spacing: 14) {
                ForEach(0..<5) { row in
                    HStack(spacing: 44) {
                        ForEach(0..<7) { column in
                            VStack(spacing: 8) {
                                WorkshopIconPlaceholder(name: ["С", "П", "О", "Д"][column % 4], side: side)
                                Text("Приложение \(row * 7 + column + 1)").font(.ui(12.5, .medium))
                                    .foregroundStyle(Theme.text).lineLimit(1)
                            }.frame(width: 106)
                        }
                    }
                }
            }.frame(maxHeight: .infinity)
            WorkshopShelfContent(items: entries, iconSize: side, loadsRuntimeFacts: false, snapshotContentOnly: true)
                .padding(.bottom, 30)
        }.frame(width: 1280, height: 720).background(Theme.background).preferredColorScheme(.dark)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(image.width == 2560)
        #expect(image.height == 1440)
        if let output = ProcessInfo.processInfo.environment["SETKA_UI_SNAPSHOT_PATH"] {
            let bitmap = NSBitmapImageRep(cgImage: image)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: output))
        }
    }
}
