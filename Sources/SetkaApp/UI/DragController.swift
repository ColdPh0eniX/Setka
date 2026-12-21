import AppKit
import SwiftUI
import SetkaCore

/// Где идёт перетаскивание: по странице или внутри раскрытой группы.
enum DragContext: Equatable {
    case page
    case group(String)
}

/// Весь стейт drag-and-drop; view остаются тупыми.
@MainActor
final class DragController: ObservableObject {
    static let shared = DragController()

    @Published private(set) var draggingNode: GridNode?
    @Published private(set) var context: DragContext = .page
    @Published var dragLocation: CGPoint = .zero
    /// Индекс вставки в текущем расположении (reorder); меняется с задержкой,
    /// чтобы иконки не прыгали при каждом пересечении ячейки.
    @Published private(set) var targetIndex: Int?
    /// Узел под курсором (кандидат в группу) — цель слегка растёт сразу.
    @Published private(set) var pendingGroupCandidateID: String?
    /// Кандидат подтверждён паузой ≥0.3 с — кольцо-шампань, бросок создаст группу.
    @Published private(set) var groupCandidateID: String?

    /// Метрики регистрируются layout-кодом (PagesView / GroupView).
    var pageMetrics = GridMetrics()
    var groupMetrics = GridMetrics()
    /// Рамка полки мастерской в координатах "root" (нулевая, если полки нет).
    /// Полка — витрина, а не раскладка: жест, начатый внутри неё, не должен
    /// ни таскать иконки, ни листать страницы.
    var shelfFrame: CGRect = .zero

    private var dwellTask: Task<Void, Never>?
    private var edgeTask: Task<Void, Never>?
    private var pendingReorderIndex: Int?
    private var reorderTask: Task<Void, Never>?
    private var springTask: Task<Void, Never>?
    /// Иконка уже побывала внутри панели группы: до этого момента даём широкий
    /// коридор от плитки до панели (spring-loading открывает панель не под курсором).
    private var enteredGroupPanel = false

    var isDragging: Bool { draggingNode != nil }

    // MARK: - Жизненный цикл жеста

    func begin(_ node: GridNode, context: DragContext) {
        guard draggingNode == nil else { return }
        draggingNode = node
        self.context = context
        targetIndex = nil
        groupCandidateID = nil
    }

    func update(location: CGPoint) {
        dragLocation = location
        guard let dragging = draggingNode else { return }

        // Вынос за границы раскрытой папки: панель закрывается,
        // перенос продолжается по странице.
        if case .group = context, groupMetrics.frame != .zero {
            if groupMetrics.frame.contains(location) {
                enteredGroupPanel = true
            }
            let margin: CGFloat = enteredGroupPanel ? 28 : 300
            if !groupMetrics.frame.insetBy(dx: -margin, dy: -margin).contains(location) {
                AppState.shared.openGroupID = nil
                context = .page
                enteredGroupPanel = false
                clearTargets()
            }
        }

        let metrics = currentMetrics
        // Края лежат за пределами ячеек: проверяем их до indexAt.
        if case .page = context, let direction = metrics.edgeDirection(at: location) {
            startEdgeFlip(direction: direction)
        } else {
            stopEdgeFlip()
        }
        guard let cell = metrics.indexAt(location) else {
            clearTargets()
            return
        }

        let rest = arrangementWithoutDragged()

        // Как в iOS: курсор над телом чужой иконки → намерение «в папку»,
        // ряд НЕ раздвигается; в промежутке между иконками → reorder с задержкой.
        if case .page = context, cell < rest.count {
            let center = metrics.center(of: cell)
            let dx = abs(location.x - center.x) / metrics.cellSize.width
            let dy = abs(location.y - center.y) / metrics.cellSize.height
            if dx < 0.36, dy < 0.36 {
                let target = rest[cell]
                if target.id != dragging.id, Self.isValidCandidate(dragging: dragging, target: target) {
                    setGroupCandidate(target.id)
                    return
                }
            }
        }

        // Промежуток между иконками → reorder (иконки раздвигаются после паузы).
        cancelGroupCandidate()
        scheduleReorder(min(cell, rest.count))
    }

    /// Раздвигание ряда — только если курсор задержался в одном слоте ≥0.22 с.
    private func scheduleReorder(_ index: Int) {
        guard targetIndex != index, pendingReorderIndex != index else { return }
        pendingReorderIndex = index
        reorderTask?.cancel()
        reorderTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, let self, self.pendingReorderIndex == index else { return }
            self.targetIndex = index
        }
    }

    func end() {
        defer { reset() }
        guard let dragging = draggingNode else { return }
        stopEdgeFlip()
        switch context {
        case .page:
            dropOnPage(dragging)
        case .group(let groupID):
            dropForGroup(dragging, groupID: groupID)
        }
        // Страницы, оставшиеся без иконок, исчезают.
        AppState.shared.cleanupEmptyPages()
    }

    func cancel() { reset() }

    private func reset() {
        draggingNode = nil
        targetIndex = nil
        groupCandidateID = nil
        pendingGroupCandidateID = nil
        dwellTask?.cancel(); dwellTask = nil
        springTask?.cancel(); springTask = nil
        pendingReorderIndex = nil
        reorderTask?.cancel(); reorderTask = nil
        stopEdgeFlip()
        enteredGroupPanel = false
        context = .page
    }

    private func clearTargets() {
        targetIndex = nil
        pendingReorderIndex = nil
        reorderTask?.cancel(); reorderTask = nil
        cancelGroupCandidate()
    }

    private var currentMetrics: GridMetrics {
        if case .group = context { return groupMetrics }
        return pageMetrics
    }

    // MARK: - Отображаемый порядок

    /// Узлы страницы/группы, как их надо показывать во время перетаскивания:
    /// перетаскиваемый скрыт, на месте вставки — «дырка».
    func displayNodes(_ nodes: [GridNode], pageIndex: Int) -> [GridNode] {
        guard case .page = context, let dragging = draggingNode else { return nodes }
        var rest = nodes.filter { $0.id != dragging.id }
        if pageIndex == AppState.shared.currentPage,
           groupCandidateID == nil,
           let t = targetIndex {
            rest.insert(dragging, at: min(max(t, 0), rest.count))
        }
        return rest
    }

    /// Содержимое раскрытой группы во время переноса: перетаскиваемый скрыт,
    /// на месте вставки — «дырка» (работает и для чужого приложения — spring-loading).
    func displayGroupChildren(_ children: [GridNode], groupID: String) -> [GridNode] {
        guard case .group(let gid) = context, gid == groupID,
              let dragging = draggingNode else { return children }
        var rest = children.filter { $0.id != dragging.id }
        if groupMetrics.frame.contains(dragLocation), let t = targetIndex {
            rest.insert(dragging, at: min(max(t, 0), rest.count))
        }
        return rest
    }

    private func arrangementWithoutDragged() -> [GridNode] {
        guard let dragging = draggingNode else { return [] }
        switch context {
        case .page:
            return AppState.shared.currentPageNodes.filter { $0.id != dragging.id }
        case .group(let gid):
            guard let group = AppState.shared.group(withID: gid) else { return [] }
            return group.children.filter { $0.id != dragging.id }
        }
    }

    /// Приложение можно бросить на приложение/группу; группу — только на группу (диалог).
    private static func isValidCandidate(dragging: GridNode, target: GridNode) -> Bool {
        switch (dragging, target) {
        case (.app, _): return true
        case (.group, .group): return true
        case (.group, .app): return false
        }
    }

    // MARK: - Кандидат на группу (dwell-таймер)

    private func setGroupCandidate(_ id: String) {
        // Пока висим над иконкой, ряд не раздвигается.
        pendingReorderIndex = nil
        reorderTask?.cancel(); reorderTask = nil

        guard groupCandidateID != id else { return }
        guard pendingGroupCandidateID != id else { return } // таймер уже идёт
        pendingGroupCandidateID = id
        dwellTask?.cancel()
        dwellTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.pendingGroupCandidateID == id else { return }
            self.groupCandidateID = id
            self.targetIndex = nil // «дырка» закрывается: намерение — в папку
            self.scheduleSpringOpen(candidateID: id)
        }
    }

    /// Spring-loading: приложение задержалось над папкой ещё дольше —
    /// папка раскрывается для точного размещения внутри.
    private func scheduleSpringOpen(candidateID: String) {
        guard case .app = draggingNode, candidateID.hasPrefix("group:") else { return }
        let groupID = String(candidateID.dropFirst("group:".count))
        springTask?.cancel()
        springTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self, self.groupCandidateID == candidateID else { return }
            self.groupMetrics = GridMetrics() // ждём свежую геометрию панели
            self.enteredGroupPanel = false    // курсор пока на плитке, не в панели
            AppState.shared.openGroupID = groupID
            self.context = .group(groupID)
            self.cancelGroupCandidate()
            self.targetIndex = nil
        }
    }

    private func cancelGroupCandidate() {
        pendingGroupCandidateID = nil
        dwellTask?.cancel(); dwellTask = nil
        springTask?.cancel(); springTask = nil
        groupCandidateID = nil
    }

    // MARK: - Перелистывание у края

    private var edgeDirection = 0

    private func startEdgeFlip(direction: Int) {
        guard edgeDirection != direction else { return }
        stopEdgeFlip()
        edgeDirection = direction
        edgeTask = Task { [weak self] in
            // Первое перелистывание — быстро, дальше — с настроенным интервалом.
            try? await Task.sleep(for: .milliseconds(350))
            while !Task.isCancelled {
                guard let self else { return }
                let state = AppState.shared
                // У правого края за последней страницей создаётся новая
                // (пустая исчезнет сама, если на неё ничего не положить).
                if direction > 0, state.currentPage >= state.pages.count - 1 {
                    state.createTrailingPageForDrag()
                }
                state.goToPage(state.currentPage + direction)
                self.targetIndex = nil
                self.pendingReorderIndex = nil
                let interval = max(0.3, AppState.shared.settings.edgeFlipDelay)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func stopEdgeFlip() {
        edgeDirection = 0
        edgeTask?.cancel(); edgeTask = nil
    }

    // MARK: - Коммиты

    private func dropOnPage(_ dragging: GridNode) {
        let state = AppState.shared
        let page = state.currentPage

        if let candidateID = groupCandidateID {
            switch dragging {
            case .app(let draggedPath):
                state.updateLayout { layout in
                    LayoutOps.combine(draggedPath: draggedPath, targetNodeID: candidateID,
                                      in: &layout, fallbackPage: page,
                                      newGroupName: L10n.text("Группа", "Folder"))
                }
            case .group(let draggedGroup):
                // Папка на папку: спрашиваем пользователя — объединить или вложить.
                guard candidateID.hasPrefix("group:") else { return }
                let targetID = String(candidateID.dropFirst("group:".count))
                state.presentFolderDropPrompt(draggedID: draggedGroup.id, targetID: targetID)
            }
        } else if let t = targetIndex {
            state.updateLayout { layout in
                LayoutOps.move(nodeID: dragging.id, in: &layout, toPage: page, at: t)
            }
        }
    }

    private func dropForGroup(_ dragging: GridNode, groupID: String) {
        guard case .app(let path) = dragging else { return }
        let state = AppState.shared

        if groupMetrics.frame != .zero, groupMetrics.frame.contains(dragLocation) {
            // Внутри панели: точное размещение (работает и для чужого
            // приложения после spring-loading — placeApp переносит источник).
            let index = targetIndex ?? Int.max / 2
            state.updateLayout { layout in
                LayoutOps.placeApp(path: path, inGroup: groupID, at: index, in: &layout)
            }
        } else {
            let page = state.currentPage
            let index = state.dropIndexOnPage(at: dragLocation)
            state.updateLayout { layout in
                LayoutOps.extractFromGroup(path: path, groupID: groupID,
                                           in: &layout, toPage: page, at: index)
            }
        }
        if state.group(withID: groupID) == nil { state.openGroupID = nil }
    }
}
