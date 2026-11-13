import SwiftUI
import SetkaCore

/// Корневой вид оверлея: фон, поиск, страницы, группа, перетаскиваемая иконка.
struct RootView: View {
    @ObservedObject private var state = AppState.shared
    @ObservedObject private var drag = DragController.shared
    @Environment(\.openSettings) private var openSettings
    @State private var isPanningPages = false
    @State private var showInfo = false

    var body: some View {
        GeometryReader { viewport in
        ZStack {
            BackgroundView()
                .contentShape(Rectangle())
                .onTapGesture {
                    if state.openGroupID != nil {
                        state.openGroupID = nil
                    } else {
                        OverlayController.shared.hide()
                    }
                }

            VStack(spacing: 0) {
                if let error = state.persistenceError {
                    HStack(spacing: 12) {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.ui(12)).foregroundStyle(Theme.text)
                        Spacer()
                        Button("Закрыть") { state.dismissPersistenceError() }.buttonStyle(.plain)
                    }
                    .padding(12).background(Theme.raised)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent, lineWidth: 1))
                    .padding(.horizontal, 36).padding(.top, 12)
                    .accessibilityLabel("Не удалось сохранить изменение. " + error)
                }
                SearchBarView()
                    .padding(.top, 48)
                    .padding(.bottom, 10)

                // Имя страницы-категории; высота зарезервирована, чтобы сетка не прыгала.
                Text(state.currentPageName ?? " ")
                    .font(.display(15, .medium))
                    .tracking(1.2)
                    .foregroundStyle(Theme.textDim)
                    .frame(height: 18)
                    .padding(.bottom, 8)
                    .allowsHitTesting(false)
                    .animation(nil, value: state.currentPage)

                if state.pages.isEmpty {
                    Spacer()
                    Text(state.searchQuery.isEmpty ? "Приложения не найдены" : "Ничего не найдено")
                        .font(.ui(16))
                        .foregroundStyle(Theme.textDim)
                        .allowsHitTesting(false)
                    Spacer()
                } else {
                    PagesView()
                }

                // Полка мастерской — под сеткой, над точками, на всех страницах.
                // Пустая не занимает ни пикселя (см. WorkshopShelfView).
                if state.settings.showWorkshop { WorkshopShelfView() }

                PageDotsView()
                    .padding(.bottom, 28)
                    .padding(.top, 12)
            }
            .blur(radius: state.openGroupID != nil || state.folderDropPrompt != nil
                  || state.showPageManager ? 8 : 0)
            .accessibilityHidden(state.openGroupID != nil || state.folderDropPrompt != nil || state.showPageManager)

            // Раскрытая группа поверх притемнённой сетки.
            if let groupID = state.openGroupID, let group = state.group(withID: groupID) {
                Color.black.opacity(0.35)
                    .contentShape(Rectangle())
                    .onTapGesture { state.openGroupID = nil }
                GroupView(group: group)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
            }

            // Диалог «папка на папку».
            if let prompt = state.folderDropPrompt {
                Color.black.opacity(0.35)
                    .contentShape(Rectangle())
                    .onTapGesture { state.cancelFolderDrop() }
                FolderDropDialog(prompt: prompt)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }

            // Иконка, следующая за курсором при перетаскивании.
            if let dragging = drag.draggingNode {
                DraggedNodeView(node: dragging)
                    .position(drag.dragLocation)
                    .allowsHitTesting(false)
            }

            // Шестерёнка настроек в правом верхнем углу;
            // слева — признак включённого режима 2 (одна деталь, без анимации).
            VStack {
                HStack {
                    if state.controlMode {
                        ControlModeMark()
                            .padding(.top, 44)
                            .padding(.leading, 28)
                    }
                    Spacer()
                    CornerButton(symbol: "gearshape") {
                        OverlayController.shared.hide()
                        openSettings()
                    }
                    .padding(.top, 44)
                    .padding(.trailing, 28)
                }
                Spacer()
            }

            // «i» — о программе (слева внизу); страницы — справа внизу.
            VStack {
                Spacer()
                HStack {
                    CornerButton(symbol: "info") {
                        showInfo.toggle()
                    }
                    .popover(isPresented: $showInfo, arrowEdge: .top) {
                        InfoPopover()
                    }
                    .padding(.leading, 28)
                    Spacer()
                    CornerButton(symbol: "rectangle.stack") {
                        state.showPageManager.toggle()
                    }
                    .padding(.trailing, 28)
                }
                .padding(.bottom, 28)
            }

            // Менеджер страниц.
            if state.showPageManager {
                Color.black.opacity(0.35)
                    .contentShape(Rectangle())
                    .onTapGesture { state.showPageManager = false }
                PageManagerView()
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
            }
        }
        .environment(\.gridIconLimit, ResponsiveIconLayout.side(
            viewport: viewport.size, configured: CGFloat(state.settings.iconSize),
            columns: state.settings.columns, rows: state.settings.rows,
            hasShelf: state.settings.showWorkshop && !state.workshopApps.isEmpty,
            hasError: state.persistenceError != nil))
        .coordinateSpace(name: "root")
        // Жест переноса живёт на корневом слое: он не умирает, когда иконка
        // исчезает из иерархии (смыкание ряда, перелистывание страниц).
        .simultaneousGesture(rootDragGesture)
        .ignoresSafeArea()
        .animation(.spring(duration: 0.25), value: state.openGroupID)
        .animation(.spring(duration: 0.22), value: state.folderDropPrompt)
        .animation(.spring(duration: 0.22), value: state.showPageManager)
        // Раскрытие из иконки Дока (зум от точки клика) / растворение обратно.
        .opacity(state.overlayIsVisible ? 1 : 0)
        .scaleEffect(
            state.overlayIsVisible || state.settings.reduceMotion
                ? 1
                : (state.revealFromDock ? 0.18 : 1.08),
            anchor: state.revealAnchor
        )
        .animation(state.settings.reduceMotion ? nil : .easeOut(duration: 0.28),
                   value: state.overlayIsVisible)
        }
    }

    // MARK: - Перетаскивание и панорамирование мышью

    private var rootDragGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("root"))
            .onChanged { value in
                // Жест начался на полке мастерской — не наш: оттуда ничего
                // не таскают, и страницы ею не листают. Проверка пустоты полки
                // тут не лишняя: если рамка вдруг осталась от прошлой полки,
                // она не должна глотать жесты по сетке.
                if !drag.isDragging, !isPanningPages, !state.workshopApps.isEmpty,
                   drag.shelfFrame.contains(value.startLocation) { return }
                if drag.isDragging {
                    drag.update(location: value.location)
                } else if isPanningPages {
                    state.panPages(accumulated: value.translation.width)
                } else if let (node, context) = hitNode(at: value.startLocation) {
                    drag.begin(node, context: context)
                    drag.update(location: value.location)
                } else if state.openGroupID == nil {
                    // ЛКМ по пустому месту — листаем страницы, как свайпом.
                    isPanningPages = true
                    state.panPages(accumulated: value.translation.width)
                }
            }
            .onEnded { _ in
                if isPanningPages {
                    isPanningPages = false
                    state.endPanPages()
                } else {
                    drag.end()
                }
            }
    }

    /// Узел под точкой начала жеста: элемент раскрытой группы либо ячейка страницы.
    private func hitNode(at point: CGPoint) -> (GridNode, DragContext)? {
        if let groupID = state.openGroupID {
            guard let group = state.group(withID: groupID) else { return nil }
            let metrics = drag.groupMetrics
            guard metrics.frame.contains(point),
                  let index = metrics.indexAt(point),
                  index < group.children.count else { return nil }
            return (group.children[index], .group(groupID))
        }
        let metrics = drag.pageMetrics
        guard let index = metrics.indexAt(point) else { return nil }
        let nodes = state.currentPageNodes
        guard index < nodes.count else { return nil }

        // ЛКМ считается «на иконке» только внутри её рамки (иконка + подпись);
        // остальная часть ячейки — пустота, из которой листаются страницы.
        let cell = metrics.cellSize
        let iconSide = min(CGFloat(state.settings.iconSize),
                           cell.width * 0.72, cell.height * 0.62)
        let hitWidth = min(iconSide * 1.6, cell.width * 0.95)
        let hitHeight = iconSide + 46 // padding рамки + подпись
        let center = metrics.center(of: index)
        guard abs(point.x - center.x) <= hitWidth / 2,
              abs(point.y - center.y) <= hitHeight / 2 else { return nil }

        return (nodes[index], .page)
    }
}

/// Горизонтальная лента страниц со спрингом перелистывания.
private struct PagesView: View {
    @ObservedObject private var state = AppState.shared
    @ObservedObject private var drag = DragController.shared
    @ObservedObject private var paging = PagingState.shared

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Array(state.pages.enumerated()), id: \.offset) { index, nodes in
                    // Рендерим только текущую страницу и соседей — экономия памяти.
                    Group {
                        if abs(index - state.currentPage) <= 1 {
                            GridPageView(nodes: drag.displayNodes(nodes, pageIndex: index))
                                .accessibilityElement(children: .contain)
                                .accessibilityHidden(index != state.currentPage)
                                .environment(\.pageAccessibilityVisible, index == state.currentPage)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            // Живой сдвиг за пальцами + позиция текущей страницы.
            .offset(x: -CGFloat(state.currentPage) * geo.size.width + paging.dragOffset)
            .animation(.spring(duration: 0.32, bounce: 0.12), value: state.currentPage)
            .onAppear { registerMetrics(geo) }
            .onChange(of: geo.frame(in: .named("root"))) { registerMetrics(geo) }
            .onChange(of: state.settings.columns) { registerMetrics(geo) }
            .onChange(of: state.settings.rows) { registerMetrics(geo) }
        }
    }

    private func registerMetrics(_ geo: GeometryProxy) {
        var metrics = GridMetrics()
        metrics.frame = geo.frame(in: .named("root"))
        metrics.columns = state.settings.columns
        metrics.rows = state.settings.rows
        DragController.shared.pageMetrics = metrics
        PagingState.shared.width = geo.size.width
    }
}

/// Круглая стеклянная кнопка в углу экрана.
private struct CornerButton: View {
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.textDim)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Theme.surface.opacity(0.85)))
                .overlay(Circle().strokeBorder(Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// Признак режима 2: человек должен видеть, что Сетка не только его.
/// Скромно — точка шампань и подпись, без анимации и без кнопки.
private struct ControlModeMark: View {
    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(Theme.accent)
                .frame(width: 5, height: 5)
            Text("Лана за пультом")
                .font(.ui(11.5))
                .foregroundStyle(Theme.textDim)
        }
        .padding(.horizontal, 11)
        .frame(height: 26)
        .background(Capsule().fill(Theme.surface.opacity(0.85)))
        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
        .allowsHitTesting(false)
    }
}

/// О программе: автор, назначение, ссылка на сайт.
private struct InfoPopover: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        VStack(spacing: 10) {
            Text("Сетка")
                .font(.display(21, .semibold))
                .foregroundStyle(Theme.text)

            Text("Версия \(version)")
                .font(.ui(11.5))
                .foregroundStyle(Theme.textDim)

            Rectangle()
                .fill(Theme.accent.opacity(0.55))
                .frame(width: 36, height: 1)
                .padding(.vertical, 4)

            Text("Разработал Антон Грушин")
                .font(.ui(12.5))
                .foregroundStyle(Theme.text.opacity(0.9))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Link("lanaorchestra.com", destination: URL(string: "https://lanaorchestra.com")!)
                .font(.ui(13, .medium))
                .foregroundStyle(Theme.accent)
        }
        .padding(20)
        .frame(width: 250)
        .background(Theme.surface)
    }
}

/// Иконка под курсором во время перетаскивания.
private struct DraggedNodeView: View {
    let node: GridNode

    @ObservedObject private var state = AppState.shared
    @State private var icon: NSImage?

    private var side: CGFloat { CGFloat(state.settings.iconSize) }

    var body: some View {
        ZStack {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: side, height: side)
            } else {
                RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
                    .fill(Theme.raised.opacity(0.8))
                    .frame(width: side, height: side)
            }
        }
        .scaleEffect(1.1)
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        .task(id: "\(node.id)|\(state.iconRevision)") {
            switch node {
            case .app(let path):
                icon = await IconCache.shared.icon(
                    for: path, pixelSize: side * 2,
                    customIconFile: state.appsByPath[path]?.customIconPath)
            case .group(let group):
                if let first = group.allAppPaths.first {
                    icon = await IconCache.shared.icon(
                        for: first, pixelSize: side * 2,
                        customIconFile: state.appsByPath[first]?.customIconPath)
                }
            }
        }
    }
}

// A structural Group is not an accessibility boundary. The actual card elements
// consume this page flag; modal folder contents retain the default true value.
private struct PageAccessibilityVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var pageAccessibilityVisible: Bool {
        get { self[PageAccessibilityVisibleKey.self] }
        set { self[PageAccessibilityVisibleKey.self] = newValue }
    }
}
