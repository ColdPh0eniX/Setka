import Testing
import Foundation
import Darwin
@testable import SetkaCore

// Тесты подменяют DevApps.developmentRoots — общее статическое состояние,
// поэтому сьют выполняется последовательно (без параллельных гонок).
@Suite("DevApps: манифесты приложений в разработке", .serialized)
struct DevAppsTests {
    @Test("Icon directories and FIFOs are rejected without payload reads")
    func onlyRegularIconFiles() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("workshop")
        let project = root.appendingPathComponent("project")
        let app = project.appendingPathComponent("App.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let fifo = project.appendingPathComponent("icon.fifo")
        #expect(mkfifo(fifo.path, 0o600) == 0)
        #expect(!DevApps.isIcon(fifo, insideProject: project))
        #expect(!DevApps.isIcon(app, insideProject: project))
        let ordinary = project.appendingPathComponent("icon.png")
        try Data([0]).write(to: ordinary)
        #expect(DevApps.isIcon(ordinary, insideProject: project))
        let link = project.appendingPathComponent("linked.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: ordinary)
        #expect(DevApps.isIcon(link, insideProject: project))
        let fifoLink = project.appendingPathComponent("linked-fifo.png")
        try FileManager.default.createSymbolicLink(at: fifoLink, withDestinationURL: fifo)
        #expect(!DevApps.isIcon(fifoLink, insideProject: project))
    }

    @Test("Read-only validation shares scanner policy and normalizes metadata")
    func pureValidationAndMetadata() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("workshop")
        let app = root.appendingPathComponent("project/App.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let oldRoots = DevApps.developmentRoots
        let oldRejected = DevApps.rejected
        DevApps.developmentRoots = [root]
        defer { DevApps.developmentRoots = oldRoots }
        let accepted = try DevApps.validate(manifest: DevAppManifest(name: "  Учебное  ", path: app.path,
                                      appID: "demo.app", stage: "pre-alpha")).get()
        #expect(accepted.name == "Учебное")
        #expect(accepted.stage == "dev")
        for (raw, normalized) in [("development", "dev"), ("production", "release")] {
            #expect(try DevApps.validate(manifest: DevAppManifest(path: app.path, stage: raw)).get().stage == normalized)
        }
        for stage in ["dev", "alpha", "beta", "rc", "release"] {
            #expect(try DevApps.validate(manifest: DevAppManifest(path: app.path, stage: stage)).get().stage == stage)
        }
        switch DevApps.validate(manifest: DevAppManifest(path: app.path, stage: "btea")) {
        case .failure(.badMetadata): break
        default: Issue.record("Unknown stage accepted")
        }
        for appID in ["", "../escape", "space name", "demo\n", "demo\r", "demo\r\n", "demo\u{2028}", "демо", String(repeating: "x", count: 65)] {
            switch DevApps.validate(manifest: DevAppManifest(path: app.path, appID: appID)) {
            case .failure(.badMetadata): break
            default: Issue.record("Invalid appID accepted")
            }
        }
        let manifestFile = base.appendingPathComponent("manifest.json")
        try JSONEncoder().encode(DevAppManifest(path: app.path)).write(to: manifestFile)
        #expect(try DevApps.validate(file: manifestFile).get().appID == nil)
        #expect(DevApps.rejected == oldRejected)
    }

    @Test("Манифест читается; имя и иконка необязательны")
    func manifestDecoding() throws {
        let full = #"{"name":"Сирин","path":"/tmp/Sirin.app","icon":"/tmp/icon.png"}"#
        let m = try JSONDecoder().decode(DevAppManifest.self, from: Data(full.utf8))
        #expect(m.name == "Сирин")
        #expect(m.icon == "/tmp/icon.png")

        let minimal = #"{"path":"/tmp/Sirin.app"}"#
        let m2 = try JSONDecoder().decode(DevAppManifest.self, from: Data(minimal.utf8))
        #expect(m2.name == nil)
        #expect(m2.path == "/tmp/Sirin.app")
    }

    @Test("Сканер подхватывает манифест и помечает приложение как dev")
    func scannerPicksUpManifest() throws {
        // Временный «.app» с Info.plist и манифест на него.
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("setka-devapps-\(UUID().uuidString)", isDirectory: true)
        let app = tmp.appendingPathComponent("Demo.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try "<plist version=\"1.0\"><dict></dict></plist>"
            .write(to: app.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let manifest = DevAppManifest(name: "Демо", path: tmp.appendingPathComponent("Demo.app").path)
        let items = AppScanner().scan(roots: [], extraManifests: [manifest])
        #expect(items.count == 1)
        #expect(items.first?.isDev == true)
        #expect(items.first?.name == "Демо")
    }

    // MARK: - Валидация «мастерской» (0.1)

    /// Временное дерево `<root>/_Разработка/<project>/dist/<App>.app` + папка DevApps
    /// со своим JSON. Возвращает всё нужное для вызова `DevApps.manifests(in:)`.
    private struct Workshop {
        let root: URL          // временный корень (уборка целиком в defer у теста)
        let developmentRoot: URL   // …/_Разработка
        let devAppsDir: URL     // папка с JSON-манифестами
        let projectDir: URL     // …/_Разработка/<project>
        let appPath: URL        // …/dist/<App>.app
    }

    private func makeWorkshop(project: String = "Демо-проект",
                              appName: String = "Demo.app",
                              rootName: String = "_Разработка") throws -> Workshop {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("setka-workshop-\(UUID().uuidString)",
                                                                isDirectory: true)
        let developmentRoot = root.appendingPathComponent(rootName, isDirectory: true)
        let projectDir = developmentRoot.appendingPathComponent(project, isDirectory: true)
        let distDir = projectDir.appendingPathComponent("dist", isDirectory: true)
        let appContents = distDir.appendingPathComponent("\(appName)/Contents", isDirectory: true)
        try fm.createDirectory(at: appContents, withIntermediateDirectories: true)
        try "<plist version=\"1.0\"><dict></dict></plist>"
            .write(to: appContents.appendingPathComponent("Info.plist"),
                  atomically: true, encoding: .utf8)

        let devAppsDir = root.appendingPathComponent("DevApps", isDirectory: true)
        try fm.createDirectory(at: devAppsDir, withIntermediateDirectories: true)

        return Workshop(root: root, developmentRoot: developmentRoot, devAppsDir: devAppsDir,
                        projectDir: projectDir, appPath: distDir.appendingPathComponent(appName))
    }

    private func writeManifest(_ manifest: DevAppManifest, name: String, in dir: URL) throws {
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: dir.appendingPathComponent("\(name).json"))
    }

    /// Пустой .app-бандл по произвольному пути внутри мастерской.
    @discardableResult
    private func makeBundle(at url: URL) throws -> URL {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try "<plist version=\"1.0\"><dict></dict></plist>"
            .write(to: contents.appendingPathComponent("Info.plist"),
                   atomically: true, encoding: .utf8)
        return url
    }

    @Test("Путь внутри <проект>/dist/*.app принимается")
    func pathInsideWorkshopAccepted() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        try writeManifest(DevAppManifest(path: ws.appPath.path), name: "demo", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.count == 1)
        #expect(DevApps.rejected.isEmpty)
    }

    /// Правило больше не требует именно `dist`: живые проекты Антона разложены
    /// иначе (`_Свиток/Svitok/dist`, `_1_Lana/_01_Интерфейс/dist`,
    /// `_Оберег/obereg-app`) — раньше из четырёх проходил один.
    @Test("Путь внутри проекта на любой глубине принимается (dist не обязателен)")
    func pathAtAnyDepthInsideProjectAccepted() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        // Прямо в папке проекта — как у Оберега.
        let shallow = try makeBundle(at: ws.projectDir.appendingPathComponent("Оберег.app"))
        // Глубоко — как у Ланы и Свитка.
        let deep = try makeBundle(at: ws.projectDir
            .appendingPathComponent("_01_Интерфейс/dist/Лана.app"))

        try writeManifest(DevAppManifest(path: shallow.path), name: "shallow", in: ws.devAppsDir)
        try writeManifest(DevAppManifest(path: deep.path), name: "deep", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.count == 2)
        #expect(DevApps.rejected.isEmpty)
    }

    @Test(".app прямо в корне мастерской (без папки проекта) не принимается")
    func appDirectlyInWorkshopRootRejected() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        let loose = try makeBundle(at: ws.developmentRoot.appendingPathComponent("Loose.app"))
        try writeManifest(DevAppManifest(path: loose.path), name: "loose", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected.first?.reason == .pathOutsideWorkshop)
    }

    @Test("Папка проекта определяется по первому компоненту после корня")
    func projectDirectoryIsFirstComponentAfterRoot() throws {
        let ws = try makeWorkshop(project: "_Свиток")
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        let deep = ws.projectDir.appendingPathComponent("Svitok/dist/Svitok.app")
        #expect(DevApps.workshopProjectDirectory(for: deep)?.lastPathComponent == "_Свиток")
    }

    @Test("Иконка из чужого проекта не проходит и при глубоком пути")
    func iconFromAnotherProjectRejectedForDeepPath() throws {
        let ws = try makeWorkshop(project: "_Свиток")
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        let deep = try makeBundle(at: ws.projectDir.appendingPathComponent("Svitok/dist/Svitok.app"))
        // Иконка лежит в соседнем проекте — папка проекта по-прежнему считается,
        // и такой манифест отклоняется целиком.
        let otherProject = ws.developmentRoot.appendingPathComponent("_Оберег", isDirectory: true)
        try FileManager.default.createDirectory(at: otherProject, withIntermediateDirectories: true)
        let icon = otherProject.appendingPathComponent("icon.png")
        try Data([0]).write(to: icon)

        try writeManifest(DevAppManifest(path: deep.path, icon: icon.path),
                          name: "svitok", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected.first?.reason == .iconOutsideProject)
    }

    @Test("Путь вне мастерской отклоняется, причина — путь_вне_мастерской")
    func pathOutsideWorkshopRejected() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        // Валидный .app, но вне _Разработка вообще.
        let outsideApp = ws.root.appendingPathComponent("Elsewhere/Sneaky.app/Contents",
                                                        isDirectory: true)
        try FileManager.default.createDirectory(at: outsideApp, withIntermediateDirectories: true)
        try "<plist version=\"1.0\"><dict></dict></plist>"
            .write(to: outsideApp.appendingPathComponent("Info.plist"),
                  atomically: true, encoding: .utf8)

        try writeManifest(DevAppManifest(path: outsideApp.deletingLastPathComponent().path),
                          name: "sneaky", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected == [RejectedDevAppManifest(file: "sneaky.json",
                                                            reason: .pathOutsideWorkshop)])
    }

    @Test("Путь-обманка «_Разработка-чужое» не проходит как «_Разработка»")
    func lookalikeDirectoryNameRejected() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        // Соседняя папка с похожим, но другим именем — не должна проходить
        // проверку по строковому hasPrefix(developmentRoot.path).
        let lookalikeRoot = ws.root.appendingPathComponent("_Разработка-чужое", isDirectory: true)
        let fakeApp = lookalikeRoot.appendingPathComponent("Чужой/dist/Fake.app/Contents",
                                                           isDirectory: true)
        try FileManager.default.createDirectory(at: fakeApp, withIntermediateDirectories: true)
        try "<plist version=\"1.0\"><dict></dict></plist>"
            .write(to: fakeApp.appendingPathComponent("Info.plist"),
                  atomically: true, encoding: .utf8)

        try writeManifest(DevAppManifest(path: fakeApp.deletingLastPathComponent().path),
                          name: "fake", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected.first?.reason == .pathOutsideWorkshop)
    }

    @Test("Симлинк из dist/ на .app вне мастерской не обходит проверку")
    func symlinkEscapeRejected() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        // Настоящий .app лежит вне мастерской.
        let realApp = ws.root.appendingPathComponent("Outside/Real.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: realApp, withIntermediateDirectories: true)
        try "<plist version=\"1.0\"><dict></dict></plist>"
            .write(to: realApp.appendingPathComponent("Info.plist"),
                  atomically: true, encoding: .utf8)
        let realAppBundle = realApp.deletingLastPathComponent()

        // Симлинк на него лежит формально внутри <проект>/dist/.
        let distDir = ws.projectDir.appendingPathComponent("dist", isDirectory: true)
        let symlinkApp = distDir.appendingPathComponent("Linked.app")
        try FileManager.default.createSymbolicLink(at: symlinkApp, withDestinationURL: realAppBundle)

        try writeManifest(DevAppManifest(path: symlinkApp.path), name: "linked", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected.first?.reason == .pathOutsideWorkshop)
    }

    @Test("Имя обрезается по пробелам")
    func nameIsTrimmed() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        try writeManifest(DevAppManifest(name: "  Демо  ", path: ws.appPath.path),
                          name: "demo", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.first?.name == "Демо")
    }

    @Test("Пустое или слишком длинное имя отклоняет манифест")
    func badNameRejected() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        try writeManifest(DevAppManifest(name: "   ", path: ws.appPath.path),
                          name: "empty", in: ws.devAppsDir)
        try writeManifest(DevAppManifest(name: String(repeating: "я", count: 65), path: ws.appPath.path),
                          name: "long", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected.count == 2)
        #expect(DevApps.rejected.allSatisfy { $0.reason == .badName })
    }

    @Test("Имя с управляющими символами (перевод строки, таб) отклоняется")
    func controlCharactersInNameRejected() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        try writeManifest(DevAppManifest(name: "Демо\nВторая строка", path: ws.appPath.path),
                          name: "newline", in: ws.devAppsDir)
        try writeManifest(DevAppManifest(name: "Демо\tТаб", path: ws.appPath.path),
                          name: "tab", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected.count == 2)
        #expect(DevApps.rejected.allSatisfy { $0.reason == .badName })
    }

    @Test("Иконка вне папки проекта отклоняет манифест целиком")
    func iconOutsideProjectRejectsWholeManifest() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        let foreignIcon = ws.root.appendingPathComponent("elsewhere-icon.png")
        try Data([0]).write(to: foreignIcon)

        try writeManifest(DevAppManifest(path: ws.appPath.path, icon: foreignIcon.path),
                          name: "demo", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected.first?.reason == .iconOutsideProject)
    }

    @Test("Иконка внутри папки проекта принимается")
    func iconInsideProjectAccepted() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        let icon = ws.projectDir.appendingPathComponent("Support/icon.png")
        try FileManager.default.createDirectory(at: icon.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data([0]).write(to: icon)

        try writeManifest(DevAppManifest(path: ws.appPath.path, icon: icon.path),
                          name: "demo", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.count == 1)
        #expect(DevApps.rejected.isEmpty)
    }

    @Test("Битый JSON отклоняется с причиной не_читается")
    func unreadableManifestRejected() throws {
        let ws = try makeWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.developmentRoot]

        try "не json вовсе".write(to: ws.devAppsDir.appendingPathComponent("broken.json"),
                                  atomically: true, encoding: .utf8)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected.first?.reason == .unreadable)
    }

    // MARK: - Второй корень мастерской (_Лана, для сборок Сирина)

    /// Отдельная временная мастерская с ДВУМЯ корнями (`_Разработка` и `_Лана`) —
    /// для тестов, которым нужны оба сразу, а не подмена `makeWorkshop`.
    private struct TwoRootWorkshop {
        let root: URL
        let devRoot: URL   // …/_Разработка
        let lanaRoot: URL  // …/_Лана
        let devAppsDir: URL
    }

    private func makeTwoRootWorkshop() throws -> TwoRootWorkshop {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("setka-workshop-\(UUID().uuidString)",
                                                                 isDirectory: true)
        let devRoot = root.appendingPathComponent("_Разработка", isDirectory: true)
        let lanaRoot = root.appendingPathComponent("_Лана", isDirectory: true)
        let devAppsDir = root.appendingPathComponent("DevApps", isDirectory: true)
        try fm.createDirectory(at: devAppsDir, withIntermediateDirectories: true)
        return TwoRootWorkshop(root: root, devRoot: devRoot, lanaRoot: lanaRoot, devAppsDir: devAppsDir)
    }

    @Test("Путь <_Лана>/_Плеер/Sirin/dist/Sirin-zhar.app принимается, проект — _Лана/_Плеер")
    func secondRootLanaAccepted() throws {
        let ws = try makeTwoRootWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.devRoot, ws.lanaRoot]

        let sirinApp = try makeBundle(at: ws.lanaRoot
            .appendingPathComponent("_Плеер/Sirin/dist/Sirin-zhar.app"))

        let projectDir = DevApps.workshopProjectDirectory(for: sirinApp)
        #expect(projectDir?.path == ws.lanaRoot.appendingPathComponent("_Плеер", isDirectory: true).path)

        try writeManifest(DevAppManifest(path: sirinApp.path), name: "sirin", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.count == 1)
        #expect(DevApps.rejected.isEmpty)
    }

    @Test("Путь-обманка «_Лана-чужое» не проходит как «_Лана»")
    func lanaLookalikeDirectoryNameRejected() throws {
        let ws = try makeTwoRootWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.devRoot, ws.lanaRoot]

        let lookalikeRoot = ws.root.appendingPathComponent("_Лана-чужое", isDirectory: true)
        let fakeApp = try makeBundle(at: lookalikeRoot.appendingPathComponent("Чужой/dist/Fake.app"))

        try writeManifest(DevAppManifest(path: fakeApp.path), name: "fake", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected.first?.reason == .pathOutsideWorkshop)
    }

    @Test(".app в папке, которой нет в списке корней мастерской, не проходит")
    func pathOutsideBothRootsRejected() throws {
        let ws = try makeTwoRootWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.devRoot, ws.lanaRoot]

        // Аналог «_Проекты/Входящие/X.app» — папка вне обоих корней мастерской.
        let strayApp = try makeBundle(at: ws.root.appendingPathComponent("Входящие/X.app"))

        try writeManifest(DevAppManifest(path: strayApp.path), name: "stray", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected.first?.reason == .pathOutsideWorkshop)
    }

    @Test("Иконка из проекта другого корня мастерской не проходит")
    func iconFromProjectOfOtherRootRejected() throws {
        let ws = try makeTwoRootWorkshop()
        defer { try? FileManager.default.removeItem(at: ws.root) }
        DevApps.developmentRoots = [ws.devRoot, ws.lanaRoot]

        let sirinApp = try makeBundle(at: ws.lanaRoot
            .appendingPathComponent("_Плеер/Sirin/dist/Sirin-zhar.app"))

        // Иконка лежит в проекте другого корня (_Разработка/_Оберег), а не в _Лана/_Плеер.
        let otherProject = ws.devRoot.appendingPathComponent("_Оберег", isDirectory: true)
        try FileManager.default.createDirectory(at: otherProject, withIntermediateDirectories: true)
        let icon = otherProject.appendingPathComponent("icon.png")
        try Data([0]).write(to: icon)

        try writeManifest(DevAppManifest(path: sirinApp.path, icon: icon.path),
                          name: "sirin", in: ws.devAppsDir)
        let accepted = DevApps.manifests(in: ws.devAppsDir)
        #expect(accepted.isEmpty)
        #expect(DevApps.rejected.first?.reason == .iconOutsideProject)
    }
}
