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
            AppItem(path: "/synthetic/delo-release.app", name: "Дело", bundleID: nil, appID: "delo", stage: "release", version: "1.4"),
            AppItem(path: "/synthetic/delo-beta.app", name: "Дело", bundleID: nil, appID: "delo", stage: "beta", version: "1.5"),
            AppItem(path: "/synthetic/delo-dev.app", name: "Дело · разработка", bundleID: nil, appID: "delo", stage: "dev"),
            AppItem(path: "/synthetic/delo-alpha.app", name: "Дело", bundleID: nil, appID: "delo", stage: "alpha", version: "1.6.12345-alpha"),
            AppItem(path: "/synthetic/pisar.app", name: "Писарь", bundleID: nil, version: "2.0"),
            AppItem(path: "/synthetic/svitok.app", name: "Свиток", bundleID: nil),
            AppItem(path: "/synthetic/obereg.app", name: "Оберег", bundleID: nil, stage: "rc")
        ]
        let side = ResponsiveIconLayout.side(viewport: CGSize(width: 1280, height: 720),
                                             configured: 96, columns: 7, rows: 5, hasShelf: true)
        #expect((52...55).contains(side))
        // Native ScrollView does not render its content in ImageRenderer on this OS.
        // Render the SAME row directly, plus a synthetic grid with an independent shelf size.
        let content = VStack(spacing: 0) {
            Text("Сетка · учебная композиция 1280×720").font(.ui(15, .medium))
                .foregroundStyle(Theme.graphite.textDim).padding(.top, 32).padding(.bottom, 24)
            VStack(spacing: 14) {
                ForEach(0..<5) { row in
                    HStack(spacing: 44) {
                        ForEach(0..<7) { column in
                            VStack(spacing: 8) {
                                WorkshopIconPlaceholder(name: ["С", "П", "О", "Д"][column % 4], side: side)
                                Text("Приложение \(row * 7 + column + 1)").font(.ui(12.5, .medium))
                                    .foregroundStyle(Theme.graphite.text).lineLimit(1)
                            }.frame(width: 106)
                        }
                    }
                }
            }.frame(maxHeight: .infinity)
            WorkshopShelfContent(items: entries, iconSize: 56, loadsRuntimeFacts: false, snapshotContentOnly: true)
                .padding(.bottom, 30)
        }.frame(width: 1280, height: 720).background(Theme.graphite.background).preferredColorScheme(.dark)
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

    @Test @MainActor func centeredPanelUsesOnlyItsCardsAndInsets() throws {
        let entries = (0..<3).map {
            AppItem(path: "/synthetic/\($0).app", name: "Приложение с длинным именем",
                    bundleID: nil, stage: "beta", version: "1.4")
        }
        for side in [CGFloat(32), 56, 96] {
            let metrics = WorkshopShelfMetrics(side: side)
            #expect(metrics.height == side + 50)
            #expect(metrics.badgeHeight - metrics.badgeExtension == (side == 32 ? 4 : 6))
            let content = WorkshopShelfContent(items: entries, iconSize: side,
                                               loadsRuntimeFacts: false, snapshotContentOnly: true)
                .environment(\.setkaPalette, .orchestra)
                .frame(width: 720)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 1
            let image = try #require(renderer.cgImage)
            #expect(image.height == Int(side) + 50)
            #expect(image.width == 720)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let expectedWidth = 3 * max(80, Int(side) + 16) + 2 * 8 + 2 * 14
            let margin = (image.width - expectedWidth) / 2
            let y = image.height / 2
            for x in [margin - 3, image.width - margin + 3] {
                let pixel = try #require(bitmap.colorAt(x: x, y: y))
                #expect(pixel.alphaComponent < 0.05)
            }
            for x in [margin + 3, image.width - margin - 3] {
                let pixel = try #require(bitmap.colorAt(x: x, y: y))
                #expect(pixel.alphaComponent > 0.9)
            }
        }
    }

    @Test @MainActor func longVersionYieldsToStageOnNarrowBadge() throws {
        func badge(stage: WorkshopStage?, version: String?) throws -> CGImage {
            let renderer = ImageRenderer(content: WorkshopStageBadge(stage: stage, version: version, height: 16))
            renderer.proposedSize = ProposedViewSize(width: 80, height: nil)
            renderer.scale = 1
            return try #require(renderer.cgImage)
        }
        let stage = try badge(stage: .beta, version: nil)
        let short = try badge(stage: .beta, version: "1.4")
        let long = try badge(stage: .beta, version: "2026.12.18-rc.12")
        let version = try badge(stage: nil, version: "2026.12.18-rc.12")
        #expect(short.width > stage.width)
        #expect(long.width == stage.width)
        #expect(version.width <= 80)
        #expect(version.height == 16)
    }
}
