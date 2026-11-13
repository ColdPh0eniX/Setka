import Foundation

/// Чистые операции над раскладкой для drag-and-drop — тестируются без UI.
/// Инвариант: путь приложения уникален во всей раскладке; глубина групп ≤ 2
/// (страница → группа → группа с приложениями).
public enum LayoutOps {
    // MARK: - Поиск

    public static func locate(nodeID: String, in layout: Layout) -> (page: Int, index: Int)? {
        for (p, page) in layout.pages.enumerated() {
            if let i = page.nodes.firstIndex(where: { $0.id == nodeID }) {
                return (p, i)
            }
        }
        return nil
    }

    /// Группа по id на любой глубине.
    public static func findGroup(id: String, in layout: Layout) -> GroupNode? {
        func scan(_ nodes: [GridNode]) -> GroupNode? {
            for node in nodes {
                guard case .group(let group) = node else { continue }
                if group.id == id { return group }
                if let inner = scan(group.children) { return inner }
            }
            return nil
        }
        for page in layout.pages {
            if let found = scan(page.nodes) { return found }
        }
        return nil
    }

    /// id группы-родителя для вложенной группы (nil — группа верхнего уровня или не найдена).
    public static func parentGroupID(of groupID: String, in layout: Layout) -> String? {
        for page in layout.pages {
            for node in page.nodes {
                guard case .group(let group) = node else { continue }
                if group.children.contains(where: { $0.id == "group:\(groupID)" }) {
                    return group.id
                }
            }
        }
        return nil
    }

    /// id группы, непосредственно содержащей приложение (nil — лежит на странице).
    public static func groupContaining(path: String, in layout: Layout) -> String? {
        func scan(_ nodes: [GridNode]) -> String? {
            for node in nodes {
                guard case .group(let group) = node else { continue }
                if group.items.contains(path) { return group.id }
                if let inner = scan(group.children) { return inner }
            }
            return nil
        }
        for page in layout.pages {
            if let found = scan(page.nodes) { return found }
        }
        return nil
    }

    // MARK: - Универсальное редактирование

    /// Применить трансформацию к группе с данным id (на любой глубине).
    /// Вернувшая nil трансформация удаляет группу.
    public static func mutateGroup(id: String, in layout: inout Layout,
                                   _ transform: (GroupNode) -> GroupNode?) {
        func walk(_ nodes: [GridNode]) -> [GridNode] {
            nodes.compactMap { node in
                guard case .group(var group) = node else { return node }
                if group.id == id {
                    return transform(group).map { GridNode.group($0) }
                }
                group.children = walk(group.children)
                return .group(group)
            }
        }
        for p in layout.pages.indices {
            layout.pages[p].nodes = walk(layout.pages[p].nodes)
        }
    }

    /// Удалить узел (приложение или группу) отовсюду: страницы и все группы.
    public static func remove(nodeID: String, from layout: inout Layout) {
        func walk(_ nodes: [GridNode]) -> [GridNode] {
            nodes.compactMap { node in
                if node.id == nodeID { return nil }
                guard case .group(var group) = node else { return node }
                group.children = walk(group.children)
                return .group(group)
            }
        }
        for p in layout.pages.indices {
            layout.pages[p].nodes = walk(layout.pages[p].nodes)
        }
    }

    /// Группа растворяется, если после операции в ней осталось ≤ 1 элемента.
    public static func dissolveIfTrivial(groupID: String, in layout: inout Layout) {
        guard let group = findGroup(id: groupID, in: layout),
              group.children.count <= 1 else { return }
        if let parent = parentGroupID(of: groupID, in: layout) {
            mutateGroup(id: parent, in: &layout) { p in
                var parent = p
                guard let i = parent.children.firstIndex(where: { $0.id == "group:\(groupID)" })
                else { return parent }
                parent.children.replaceSubrange(i ... i, with: group.children)
                return parent
            }
        } else if let (p, i) = locate(nodeID: "group:\(groupID)", in: layout) {
            layout.pages[p].nodes.replaceSubrange(i ... i, with: group.children)
        }
    }

    public static func append(_ node: GridNode, to layout: inout Layout, page: Int) {
        while layout.pages.count <= page { layout.pages.append(Page()) }
        layout.pages[page].nodes.append(node)
    }

    // MARK: - Операции drag-and-drop

    /// Перенос узла на страницу `page` в позицию `index` (источник — где угодно).
    public static func move(nodeID: String, in layout: inout Layout, toPage page: Int, at index: Int) {
        guard let node = findNode(id: nodeID, in: layout) else { return }
        let sourceGroup = sourceGroupID(ofNodeID: nodeID, in: layout)
        remove(nodeID: nodeID, from: &layout)
        while layout.pages.count <= page { layout.pages.append(Page()) }
        let bounded = min(max(index, 0), layout.pages[page].nodes.count)
        layout.pages[page].nodes.insert(node, at: bounded)
        if let sourceGroup { dissolveIfTrivial(groupID: sourceGroup, in: &layout) }
    }

    /// Бросок приложения на узел: на приложение → новая группа, на группу → добавление.
    public static func combine(draggedPath: String, targetNodeID: String,
                               in layout: inout Layout, fallbackPage: Int,
                               newGroupName: String) {
        let draggedID = "app:\(draggedPath)"
        let sourceGroup = groupContaining(path: draggedPath, in: layout)
        remove(nodeID: draggedID, from: &layout)

        if targetNodeID.hasPrefix("group:") {
            let groupID = String(targetNodeID.dropFirst("group:".count))
            if findGroup(id: groupID, in: layout) != nil {
                mutateGroup(id: groupID, in: &layout) { g in
                    var group = g
                    group.children.append(.app(path: draggedPath))
                    return group
                }
            } else {
                append(.app(path: draggedPath), to: &layout, page: fallbackPage)
            }
        } else if let (p, i) = locate(nodeID: targetNodeID, in: layout),
                  case .app(let targetPath) = layout.pages[p].nodes[i] {
            layout.pages[p].nodes[i] = .group(
                GroupNode(name: newGroupName, items: [targetPath, draggedPath]))
        } else {
            append(.app(path: draggedPath), to: &layout, page: fallbackPage)
        }

        if let sourceGroup { dissolveIfTrivial(groupID: sourceGroup, in: &layout) }
    }

    /// Положить приложение внутрь группы в позицию `index`
    /// (источник — страница или другая группа; работает и для reorder внутри группы).
    public static func placeApp(path: String, inGroup groupID: String,
                                at index: Int, in layout: inout Layout) {
        let sourceGroup = groupContaining(path: path, in: layout)
        remove(nodeID: "app:\(path)", from: &layout)
        mutateGroup(id: groupID, in: &layout) { g in
            var group = g
            let bounded = min(max(index, 0), group.children.count)
            group.children.insert(.app(path: path), at: bounded)
            return group
        }
        if let sourceGroup, sourceGroup != groupID {
            dissolveIfTrivial(groupID: sourceGroup, in: &layout)
        }
    }

    /// Совместимость: reorder внутри группы.
    public static func reorderInGroup(path: String, groupID: String,
                                      in layout: inout Layout, at index: Int) {
        placeApp(path: path, inGroup: groupID, at: index, in: &layout)
    }

    /// Вынос приложения из группы на страницу; тривиальная группа растворяется.
    public static func extractFromGroup(path: String, groupID: String,
                                        in layout: inout Layout,
                                        toPage page: Int, at index: Int?) {
        remove(nodeID: "app:\(path)", from: &layout)
        while layout.pages.count <= page { layout.pages.append(Page()) }
        let nodes = layout.pages[page].nodes
        let bounded = min(max(index ?? nodes.count, 0), nodes.count)
        layout.pages[page].nodes.insert(.app(path: path), at: bounded)
        dissolveIfTrivial(groupID: groupID, in: &layout)
    }

    // MARK: - Папка на папку

    /// Можно ли вложить draggedID в targetID (лимит глубины: 2 уровня).
    public static func canNest(draggedID: String, into targetID: String, in layout: Layout) -> Bool {
        guard draggedID != targetID,
              let dragged = findGroup(id: draggedID, in: layout),
              findGroup(id: targetID, in: layout) != nil else { return false }
        let targetIsNested = parentGroupID(of: targetID, in: layout) != nil
        return !dragged.hasSubgroups && !targetIsNested
    }

    /// Объединить: содержимое dragged переходит в конец target, dragged исчезает.
    public static func mergeGroups(draggedID: String, into targetID: String,
                                   in layout: inout Layout) {
        guard draggedID != targetID,
              let dragged = findGroup(id: draggedID, in: layout) else { return }
        remove(nodeID: "group:\(draggedID)", from: &layout)
        mutateGroup(id: targetID, in: &layout) { g in
            var group = g
            group.children.append(contentsOf: dragged.children)
            return group
        }
    }

    /// Вложить: dragged становится дочерней группой target.
    public static func nestGroup(draggedID: String, into targetID: String,
                                 in layout: inout Layout) {
        guard canNest(draggedID: draggedID, into: targetID, in: layout),
              let dragged = findGroup(id: draggedID, in: layout) else { return }
        remove(nodeID: "group:\(draggedID)", from: &layout)
        mutateGroup(id: targetID, in: &layout) { g in
            var group = g
            group.children.append(.group(dragged))
            return group
        }
    }

    // MARK: - Приватное

    private static func findNode(id: String, in layout: Layout) -> GridNode? {
        func scan(_ nodes: [GridNode]) -> GridNode? {
            for node in nodes {
                if node.id == id { return node }
                if case .group(let group) = node, let inner = scan(group.children) {
                    return inner
                }
            }
            return nil
        }
        for page in layout.pages {
            if let found = scan(page.nodes) { return found }
        }
        return nil
    }

    /// Группа, из которой узел уезжает (для растворения тривиальной).
    private static func sourceGroupID(ofNodeID nodeID: String, in layout: Layout) -> String? {
        func scan(_ nodes: [GridNode]) -> String? {
            for node in nodes {
                guard case .group(let group) = node else { continue }
                if group.children.contains(where: { $0.id == nodeID }) { return group.id }
                if let inner = scan(group.children) { return inner }
            }
            return nil
        }
        for page in layout.pages {
            if let found = scan(page.nodes) { return found }
        }
        return nil
    }
}
