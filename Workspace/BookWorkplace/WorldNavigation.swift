import SwiftUI
import SwiftData

// MARK: - Что открыто в «Мироустройстве»

enum WorldPage: Equatable {
    case overview
    case location(WorldLocation)
    case organization(WorldStructure)
    case law(MetaphysicsConcept)
    case resource(WorldResource)
    case idea(WorldConcept)

    /// nil — обзор мира.
    var id: UUID? {
        switch self {
        case .overview:            return nil
        case .location(let m):     return m.id
        case .organization(let m): return m.id
        case .law(let m):          return m.id
        case .resource(let m):     return m.id
        case .idea(let m):         return m.id
        }
    }

    var section: WorldSection? {
        switch self {
        case .overview, .location: return nil
        case .organization:        return .organizations
        case .law:                 return .laws
        case .resource:            return .resources
        case .idea:                return .ideas
        }
    }

    static func == (a: WorldPage, b: WorldPage) -> Bool { a.id == b.id }
}

extension SearchResult {
    /// Карточка «Мироустройства», если найдена запись о мире.
    var worldPage: WorldPage? {
        if let location         { return .location(location) }
        if let worldStructure   { return .organization(worldStructure) }
        if let worldMetaphysics { return .law(worldMetaphysics) }
        if let worldResource    { return .resource(worldResource) }
        if let worldConcept     { return .idea(worldConcept) }
        return nil
    }
}

// MARK: - Разделы «Устройства мира»

enum WorldSection: String, CaseIterable, Identifiable {
    case organizations, laws, resources, ideas

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .organizations: return "Организации"
        case .laws:          return "Законы мира"
        case .resources:     return "Силы и ресурсы"
        case .ideas:         return "Идеи и культура"
        }
    }

    /// Название одной записи — для формы создания.
    var itemTitle: LocalizedStringKey {
        switch self {
        case .organizations: return "Организация"
        case .laws:          return "Закон"
        case .resources:     return "Сила или ресурс"
        case .ideas:         return "Идея"
        }
    }

    var icon: String {
        switch self {
        case .organizations: return "building.columns"
        case .laws:          return "atom"
        case .resources:     return "sparkles"
        case .ideas:         return "lightbulb"
        }
    }

    @MainActor
    func entries(in world: WorldBuilding?) -> [WorldEntry] {
        guard let world else { return [] }
        let entries: [WorldEntry]
        switch self {
        case .organizations: entries = (world.structures ?? []).map(WorldEntry.init)
        case .laws:          entries = (world.metaphysics ?? []).map(WorldEntry.init)
        case .resources:     entries = (world.resources ?? []).map(WorldEntry.init)
        case .ideas:         entries = (world.concepts ?? []).map(WorldEntry.init)
        }
        return entries.sortedByName
    }

    @MainActor
    func create(_ name: String, in world: WorldBuilding, context: ModelContext) -> WorldPage {
        let page: WorldPage
        switch self {
        case .organizations:
            let item = WorldStructure(name: name)
            context.insert(item)
            world.structures = (world.structures ?? []) + [item]
            page = .organization(item)
        case .laws:
            let item = MetaphysicsConcept(name: name)
            context.insert(item)
            world.metaphysics = (world.metaphysics ?? []) + [item]
            page = .law(item)
        case .resources:
            let item = WorldResource(name: name)
            context.insert(item)
            world.resources = (world.resources ?? []) + [item]
            page = .resource(item)
        case .ideas:
            let item = WorldConcept(name: name)
            context.insert(item)
            world.concepts = (world.concepts ?? []) + [item]
            page = .idea(item)
        }
        try? context.save()
        return page
    }
}

// MARK: - Запись в списке

struct WorldEntry: Identifiable {
    let id: UUID
    let name: String
    /// Тип или категория — подпись справа от названия.
    let detail: String
    let parentID: UUID?
    let page: WorldPage

    init(_ m: WorldLocation)      { id = m.id; name = m.name; detail = m.type; parentID = m.parentID; page = .location(m) }
    init(_ m: WorldStructure)     { id = m.id; name = m.name; detail = m.type; parentID = m.parentID; page = .organization(m) }
    init(_ m: MetaphysicsConcept) { id = m.id; name = m.name; detail = ""; parentID = nil; page = .law(m) }
    init(_ m: WorldResource)      { id = m.id; name = m.name; detail = ""; parentID = nil; page = .resource(m) }
    init(_ m: WorldConcept)       { id = m.id; name = m.name; detail = m.category; parentID = nil; page = .idea(m) }
}

extension [WorldEntry] {
    var sortedByName: [WorldEntry] {
        sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Вложенность

struct WorldTreeNode<Item: Identifiable> {
    let item: Item
    let depth: Int
    let hasChildren: Bool
}

/// Дерево «одно внутри другого». Ничего не теряет: запись с удалённым родителем становится
/// корневой, а замкнутый круг (А в Б, Б в А) показывается с первой записи круга.
enum WorldTree {
    static func rows<Item: Identifiable>(_ items: [Item], parent: (Item) -> UUID?,
                                         collapsed: Set<UUID> = []) -> [WorldTreeNode<Item>] where Item.ID == UUID {
        let known = Set(items.map(\.id))
        var children: [UUID: [Item]] = [:]
        var roots: [Item] = []
        for item in items {
            if let id = parent(item), id != item.id, known.contains(id) {
                children[id, default: []].append(item)
            } else {
                roots.append(item)
            }
        }

        var rows: [WorldTreeNode<Item>] = []
        var visited: Set<UUID> = []
        func visit(_ item: Item, depth: Int, visible: Bool) {
            guard visited.insert(item.id).inserted else { return }
            let kids = (children[item.id] ?? []).filter { !visited.contains($0.id) }
            if visible { rows.append(WorldTreeNode(item: item, depth: depth, hasChildren: !kids.isEmpty)) }
            for kid in kids { visit(kid, depth: depth + 1, visible: visible && !collapsed.contains(item.id)) }
        }
        roots.forEach { visit($0, depth: 0, visible: true) }
        items.forEach { visit($0, depth: 0, visible: true) }   // остались только круги
        return rows
    }

    /// Все, внутри кого лежит запись.
    static func ancestors<Item: Identifiable>(of id: UUID, in items: [Item],
                                              parent: (Item) -> UUID?) -> Set<UUID> where Item.ID == UUID {
        let parents = Dictionary(items.map { ($0.id, parent($0)) }, uniquingKeysWith: { a, _ in a })
        var result: Set<UUID> = []
        var current = parents[id] ?? nil
        while let next = current, next != id, result.insert(next).inserted {
            current = parents[next] ?? nil
        }
        return result
    }

    /// Все, кто лежит внутри записи, на любой глубине.
    static func descendants<Item: Identifiable>(of id: UUID, in items: [Item],
                                                parent: (Item) -> UUID?) -> Set<UUID> where Item.ID == UUID {
        var result: Set<UUID> = []
        var queue = [id]
        while let current = queue.popLast() {
            for item in items where parent(item) == current && item.id != id && result.insert(item.id).inserted {
                queue.append(item.id)
            }
        }
        return result
    }
}
