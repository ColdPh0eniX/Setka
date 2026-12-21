import SwiftUI
import SetkaCore

/// Корневой вид оверлея: фон, поиск, страницы, группа, перетаскиваемая иконка.
struct RootView: View {
    @ObservedObject private var state = AppState.shared

    var body: some View {
        let palette = Theme.palette(for: state.settingsForPresentation)
        let modal = state.showingWelcome || state.showingInfo
        GridOverlay()
            .disabled(modal)
            .allowsHitTesting(!modal)
            .accessibilityHidden(modal)
            .overlayPreferenceValue(TourAnchors.self) { anchors in
                if state.showingWelcome && state.overlayIsVisible {
                    GeometryReader { proxy in
                        WelcomeCard(state: state, targets: anchors.mapValues { proxy[$0] })
                    }
                }
            }
            .overlay(alignment: .bottomLeading) {
                if state.showingInfo && state.overlayIsVisible {
                    ZStack(alignment: .bottomLeading) {
                        Color.black.opacity(0.38)
                            .contentShape(Rectangle())
                            .onTapGesture { state.showingInfo = false }
                            .accessibilityHidden(true)
                        InfoCard(showTour: state.showWelcome, close: { state.showingInfo = false })
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(24)
                    }
                }
            }
            .environment(\.setkaPalette, palette)
            .tint(palette.accent)
            .environment(\.colorScheme, .dark)
    }
}

private struct GridOverlay: View {
    @Environment(\.setkaPalette) private var theme
    @ObservedObject private var state = AppState.shared
    @ObservedObject private var drag = DragController.shared
    @State private var isPanningPages = false
    @ObservedObject private var updates = BetaUpdates.shared

    var body: some View {
        GeometryReader { viewport in
        let previewing = state.settingsPreview != nil
        let settings = state.settingsForPresentation
        let isSearching = !state.searchQuery.isEmpty
        let previewLayout = previewing && !isSearching ? state.layoutForSettingsPreview : nil
        let pages = if previewing && isSearching {
            state.searchPages(itemsPerPage: settings.columns * settings.rows)
        } else {
            previewLayout?.pages.map(\.nodes) ?? state.pages
        }
        let page = min(state.currentPage, max(pages.count - 1, 0))
        let pageName = previewLayout.flatMap {
            $0.pages.indices.contains(page) ? $0.pages[page].name : nil
        } ?? (previewing ? nil : state.currentPageName)
        let panelWidth = min(max(0, viewport.size.width - 40), min(408, max(344, viewport.size.width * 0.31)))
        let hasShelf = settings.showWorkshop
        let emptyShelf = state.workshopApps.isEmpty
        let isCovered = previewing || state.showPageManager
        ZStack {
            BackgroundView()
                .contentShape(Rectangle())
                .onTapGesture {
                    if previewing { return }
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
                            .font(.ui(12)).foregroundStyle(theme.text)
                        Spacer()
                        Button(L10n.text("Закрыть", "Close")) { state.dismissPersistenceError() }.buttonStyle(.plain)
                    }
                    .padding(12).background(theme.raised)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.accent, lineWidth: 1))
                    .padding(.horizontal, 36).padding(.top, 12)
                    .accessibilityLabel(L10n.text("Не удалось сохранить изменение. ",
                                                  "Couldn’t save the change. ") + error)
                    .opacity(previewing ? 0 : 1)
                }
                SearchBarView()
                    .tourTarget(.search)
                    .disabled(previewing)
                    .padding(.top, 48)
                    .padding(.bottom, 10)

                // Имя страницы-категории; высота зарезервирована, чтобы сетка не прыгала.
                Text(pageName ?? " ")
                    .font(.display(15, .medium))
                    .tracking(1.2)
                    .foregroundStyle(theme.textDim)
                    .frame(height: 18)
                    .padding(.bottom, 8)
                    .allowsHitTesting(false)
                    .animation(nil, value: state.currentPage)

                if pages.isEmpty {
                    Spacer()
                    Text(isSearching ? L10n.text("Ничего не найдено", "No results")
                                     : L10n.text("Приложения не найдены", "No apps found"))
                        .font(.ui(16))
                        .foregroundStyle(theme.textDim)
                        .allowsHitTesting(false)
                    Spacer()
                } else {
                    PagesView(pages: pages, page: page, columns: settings.columns,
                              rows: settings.rows, previewing: previewing, reduceMotion: settings.reduceMotion)
                }

                PageDotsView(count: pages.count, page: page, reduceMotion: settings.reduceMotion,
                             choose: { state.goToPage($0) })
                    .tourTarget(.dots, visible: pages.count > 1)
                    .padding(.top, 8)
                    .padding(.bottom, hasShelf ? 10 : 28)
                    // Leave the enlarged artwork clear of the dots without moving the grid.
                    .offset(y: hasShelf && !emptyShelf && theme.isOrchestra ? -ShelfLensGeometry.headroom / 2 : 0)

                if hasShelf {
                    WorkshopShelfView(iconLimit: ResponsiveIconLayout.shelfLimit(viewport: viewport.size))
                        .padding(.bottom, 24)
                }
            }
            .disabled(state.showPageManager)
            .allowsHitTesting(!isCovered)
            .blur(radius: state.openGroupID != nil || state.folderDropPrompt != nil
                  || state.showPageManager ? 8 : 0)
            .accessibilityHidden(previewing || state.openGroupID != nil
                                 || state.folderDropPrompt != nil || state.showPageManager)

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
            if !isCovered || state.showingWelcome, state.openGroupID == nil, state.folderDropPrompt == nil {
                VStack {
                    HStack {
                        if state.controlMode {
                            ControlModeMark()
                                .padding(.top, 44)
                                .padding(.leading, 28)
                        }
                        Spacer()
                        CornerButton(symbol: "gearshape", label: L10n.text("Настройки", "Settings")) {
                            OverlayController.shared.openSettings()
                        }
                        .overlay(alignment: .topTrailing) {
                            if updates.offer != nil {
                                Circle().fill(theme.accent).frame(width: 8, height: 8)
                                    .allowsHitTesting(false)
                            }
                        }
                        .tourTarget(.settings)
                        .accessibilityValue(updates.offer == nil ? "" : L10n.text("Доступно обновление", "Update available"))
                        .padding(.top, 44)
                        .padding(.trailing, 28)
                    }
                    Spacer()
                }

                // «i» — о программе (слева внизу); страницы — справа внизу.
                VStack {
                    Spacer()
                    HStack {
                        CornerButton(symbol: "info", label: L10n.text("О Сетке", "About Setka")) {
                            state.resetScrolling()
                            state.showingInfo = true
                        }
                        .padding(.leading, 28)
                        Spacer()
                        CornerButton(symbol: "rectangle.stack", label: L10n.text("Страницы", "Pages")) {
                            state.showPageManager.toggle()
                        }
                        .tourTarget(.pages)
                        .padding(.trailing, 28)
                    }
                    .padding(.bottom, 28)
                }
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
        .overlay(alignment: .topLeading) {
            // A launch failure belongs to this presentation, never to the saved layout.
            if let message = state.launchError, !isCovered, state.persistenceError == nil {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.accent)
                    Text(message).font(.ui(13)).fixedSize(horizontal: false, vertical: true)
                    Button { state.dismissLaunchError() } label: {
                        Image(systemName: "xmark").frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.text("Закрыть сообщение", "Dismiss message"))
                }
                .foregroundStyle(theme.text)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: min(390, max(0, viewport.size.width - 48)), alignment: .leading)
                .background(theme.panel, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.border))
                .padding(.leading, 24).padding(.top, viewport.size.width > 1180 ? 18 : 96)
            }
        }
        .overlay(alignment: .trailing) {
            if previewing {
                ZStack(alignment: .trailing) {
                    // Consume the dismissing click before it can reach an app or close the grid.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { state.closeSettingsPreview() }
                        .accessibilityHidden(true)
                    SettingsView(state: state, close: state.closeSettingsPreview,
                                 chooseBackgroundImage: OverlayController.shared.chooseBackgroundImage)
                        .frame(width: panelWidth, height: min(690, max(200, viewport.size.height - 48)))
                        .contentShape(Rectangle())
                        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("root")) }) {
                            state.settingsPanelFrame = $0
                        }
                        .padding(.trailing, 20)
                }
                .opacity(state.showingWelcome ? 0 : 1)
                .allowsHitTesting(!state.showingWelcome)
                .accessibilityHidden(state.showingWelcome)
            }
        }
        .environment(\.gridIconLimit, ResponsiveIconLayout.side(
            viewport: viewport.size, configured: CGFloat(settings.iconSize),
            columns: settings.columns, rows: settings.rows,
            hasShelf: hasShelf, hasError: state.persistenceError != nil,
            shelfSize: emptyShelf ? EmptyWorkshopShelf.standardHeight - 50 : CGFloat(settings.workshopIconSize)))
        .coordinateSpace(name: "root")
        // Жест переноса живёт на корневом слое: он не умирает, когда иконка
        // исчезает из иерархии (смыкание ряда, перелистывание страниц).
        .simultaneousGesture(rootDragGesture, including: isCovered ? .subviews : .all)
        .ignoresSafeArea()
        .animation(settings.reduceMotion ? nil : .spring(duration: 0.25), value: state.openGroupID)
        .animation(settings.reduceMotion ? nil : .spring(duration: 0.22), value: state.folderDropPrompt)
        .animation(settings.reduceMotion ? nil : .spring(duration: 0.22), value: state.showPageManager)
        // Раскрытие из иконки Дока (зум от точки клика) / растворение обратно.
        .onChange(of: state.overlayIsVisible) { _, visible in
            if !visible { isPanningPages = false }
        }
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
                guard state.overlayIsVisible, state.settingsPreview == nil, !state.showPageManager else { return }
                // За жесты на полке отвечает сама полка, в том числе до первого ярлыка.
                if !drag.isDragging, !isPanningPages, state.settings.showWorkshop,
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
                guard state.overlayIsVisible, state.settingsPreview == nil, !state.showPageManager else {
                    isPanningPages = false
                    return
                }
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
    let pages: [[GridNode]]
    let page: Int
    let columns: Int
    let rows: Int
    let previewing: Bool
    let reduceMotion: Bool
    @ObservedObject private var drag = DragController.shared
    @ObservedObject private var paging = PagingState.shared

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Array(pages.enumerated()), id: \.offset) { index, nodes in
                    // Рендерим только текущую страницу и соседей — экономия памяти.
                    Group {
                        if index == page || (!previewing && abs(index - page) == 1) {
                            GridPageView(nodes: previewing ? nodes : drag.displayNodes(nodes, pageIndex: index),
                                         columns: columns, rows: rows, animateReorder: !previewing && !reduceMotion)
                                .accessibilityElement(children: .contain)
                                .accessibilityHidden(index != page || previewing)
                                .environment(\.pageAccessibilityVisible, index == page && !previewing)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            // Живой сдвиг за пальцами + позиция текущей страницы.
            .offset(x: -CGFloat(page) * geo.size.width + (previewing ? 0 : paging.dragOffset))
            .animation(previewing || reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.12), value: page)
            .onAppear { registerMetrics(geo) }
            .onChange(of: geo.frame(in: .named("root"))) { registerMetrics(geo) }
            .onChange(of: columns) { registerMetrics(geo) }
            .onChange(of: rows) { registerMetrics(geo) }
            .onChange(of: previewing) { registerMetrics(geo) }
        }
    }

    private func registerMetrics(_ geo: GeometryProxy) {
        guard !previewing else { return }
        var metrics = GridMetrics()
        metrics.frame = geo.frame(in: .named("root"))
        metrics.columns = columns
        metrics.rows = rows
        DragController.shared.pageMetrics = metrics
        PagingState.shared.width = geo.size.width
    }
}

/// Круглая стеклянная кнопка в углу экрана.
private struct CornerButton: View {
    @Environment(\.setkaPalette) private var theme
    let symbol: String
    var label: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.textDim)
                .frame(width: 34, height: 34)
                .background(Circle().fill(theme.surface.opacity(0.85)))
                .overlay(Circle().strokeBorder(theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? symbol)
    }
}

/// Признак режима 2: человек должен видеть, что Сетка не только его.
/// Скромно — точка шампань и подпись, без анимации и без кнопки.
private struct ControlModeMark: View {
    @Environment(\.setkaPalette) private var theme
    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(theme.accent)
                .frame(width: 5, height: 5)
            Text(L10n.text("Лана за пультом", "Lana in Control"))
                .font(.ui(11.5))
                .foregroundStyle(theme.textDim)
        }
        .padding(.horizontal, 11)
        .frame(height: 26)
        .background(Capsule().fill(theme.surface.opacity(0.85)))
        .overlay(Capsule().strokeBorder(theme.line, lineWidth: 1))
        .allowsHitTesting(false)
    }
}

/// Иконка под курсором во время перетаскивания.
private struct DraggedNodeView: View {
    @Environment(\.setkaPalette) private var theme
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
                    .fill(theme.raised.opacity(0.8))
                    .frame(width: side, height: side)
            }
        }
        .scaleEffect(1.1)
        .shadow(color: theme.shadow(0.45), radius: 18, y: 8)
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
