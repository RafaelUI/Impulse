import SwiftUI
import AppKit

// MARK: - Таймлайн: данные и раскладка
//
// Место события измеряется в главах: 2.5 — середина третьей. Хранится как «глава + доля внутри
// неё», поэтому при перестановке глав события едут вместе с ними. События удалённых глав
// и глав, которых ещё нет, собираются в последней колонке «Без главы».
//
// Длинное событие — две связанные точки. Всё содержимое живёт в первой (`node`), вторая
// хранит только место конца; название и описание в ней дублируются для старых версий.

/// Ширина главы в старых координатах `TimelineNode.x`.
let chapterColumnWidth: CGFloat = 300

struct TimelineColumnItem: Identifiable {
    let id: UUID
    let title: String
}

extension TimelineTrack {
    var nodes: [TimelineNode] {
        get { (try? JSONDecoder().decode([TimelineNode].self, from: nodesData)) ?? [] }
        set { nodesData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    /// События без технических точек-концов.
    var eventNodes: [TimelineNode] { TimelinePairs.split(nodes).map(\.main) }
}

extension TimelineNode {
    /// Метка «без главы»: не совпадает ни с одной главой.
    static let noColumn = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    var hasLinks: Bool { !characterIDs.isEmpty || !locationIDs.isEmpty || !roleIDs.isEmpty }
}

// MARK: - Пары точек

enum TimelinePairs {
    /// Главная точка события и конец, если событие длинное.
    static func split(_ nodes: [TimelineNode]) -> [(main: TimelineNode, end: TimelineNode?)] {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var used: Set<UUID> = []
        var result: [(main: TimelineNode, end: TimelineNode?)] = []
        for node in nodes where !used.contains(node.id) {
            used.insert(node.id)
            guard let id = node.linkedID, id != node.id, !used.contains(id), let partner = byID[id] else {
                result.append((node, nil))
                continue
            }
            used.insert(id)
            // Связи есть только у главной точки
            result.append(!node.hasLinks && partner.hasLinks ? (partner, node) : (node, partner))
        }
        return result
    }
}

// MARK: - Главы на полотне

struct TimelineColumns {
    let items: [TimelineColumnItem]
    private let index: [UUID: Int]
    /// Сколько глав занимали старые точки правее последней главы.
    private let legacySpan: CGFloat

    init(_ items: [TimelineColumnItem], tracks: [[TimelineNode]] = []) {
        self.items = items
        index = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let count = CGFloat(items.count)
        let beyond = tracks.joined().filter { $0.columnID == nil }.map { $0.x / chapterColumnWidth - count }.max() ?? 0
        legacySpan = max(beyond + 0.25, 1)
    }

    var count: Int { items.count }

    /// Место в главах. Точки без главы попадают в колонку `count`.
    func position(_ node: TimelineNode) -> CGFloat {
        if let id = node.columnID {
            let share = min(max(node.offset ?? 0, 0), Self.maxShare)
            return CGFloat(index[id] ?? count) + share
        }
        let x = max(node.x, 0) / chapterColumnWidth
        let n = CGFloat(count)
        return x < n ? x : n + min((x - n) / legacySpan, Self.maxShare)
    }

    func place(_ node: inout TimelineNode, at position: CGFloat) {
        let p = min(max(position, 0), CGFloat(count) + Self.maxShare)
        let i = Int(p)
        node.columnID = i < count ? items[i].id : TimelineNode.noColumn
        node.offset = min(p - CGFloat(i), Self.maxShare)
        node.x = p * chapterColumnWidth
    }

    private static let maxShare: CGFloat = 0.999
}

// MARK: - Событие

struct TimelineEvent: Identifiable {
    let node: TimelineNode
    var start: CGFloat
    /// nil — короткое событие.
    var end: CGFloat?

    var id: UUID { node.id }
}

// MARK: - Правки

@MainActor
enum TimelineEdit {
    static func events(in nodes: [TimelineNode], columns: TimelineColumns) -> [TimelineEvent] {
        TimelinePairs.split(nodes).map { pair in
            let a = columns.position(pair.main)
            guard let end = pair.end else { return TimelineEvent(node: pair.main, start: a, end: nil) }
            let b = columns.position(end)
            return TimelineEvent(node: pair.main, start: min(a, b), end: max(a, b))
        }
    }

    /// Приводит записи к новому виду: привязывает точки к главам, собирает содержимое длинных
    /// событий в главной точке, чинит разорванные пары. Повторный вызов ничего не меняет.
    static func normalize(_ nodes: [TimelineNode], columns: TimelineColumns) -> [TimelineNode] {
        var result: [TimelineNode] = []
        for (main, end) in TimelinePairs.split(nodes) {
            var main = main
            bind(&main, columns)
            guard var end else {
                main.linkedID = nil
                main.eventType = .instant
                result.append(main)
                continue
            }
            bind(&end, columns)
            absorb(end, into: &main)
            end.characterIDs = []; end.locationIDs = []; end.roleIDs = []
            join(&main, &end)
            result += [main, end]
        }
        // Порядок записей сохраняем: по нему выбирается главная точка
        let order = Dictionary(nodes.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        return result.sorted { order[$0.id] ?? 0 < order[$1.id] ?? 0 }
    }

    static func normalize(_ project: WritingProject, columns items: [TimelineColumnItem]) {
        let tracks = project.timelineTracks ?? []
        let all = tracks.map(\.nodes)
        let columns = TimelineColumns(items, tracks: all)
        for (track, nodes) in zip(tracks, all) {
            let new = normalize(nodes, columns: columns)
            if new != nodes { track.nodes = new }
        }
    }

    private static func bind(_ node: inout TimelineNode, _ columns: TimelineColumns) {
        if node.columnID == nil {
            // Главы на этом месте нет — старая точка ждёт: её глава могла ещё не прийти из iCloud
            let position = columns.position(node)
            guard position < CGFloat(columns.count) else { return }
            columns.place(&node, at: position)
        }
        node.x = columns.position(node) * chapterColumnWidth
    }

    /// То, что писатель успел записать в конец длинного события, переносим в начало.
    private static func absorb(_ end: TimelineNode, into main: inout TimelineNode) {
        if main.title.isEmpty {
            main.title = end.title
        } else if !end.title.isEmpty, end.title != main.title, !main.note.contains(end.title) {
            main.note += (main.note.isEmpty ? "" : "\n\n") + end.title
        }
        if main.note.isEmpty {
            main.note = end.note
        } else if !end.note.isEmpty, !main.note.contains(end.note) {
            main.note += "\n\n" + end.note
        }
        main.characterIDs += end.characterIDs.filter { !main.characterIDs.contains($0) }
        main.locationIDs += end.locationIDs.filter { !main.locationIDs.contains($0) }
        main.roleIDs += end.roleIDs.filter { !main.roleIDs.contains($0) }
    }

    private static func join(_ main: inout TimelineNode, _ end: inout TimelineNode) {
        main.linkedID = end.id; main.eventType = .range
        end.linkedID = main.id; end.eventType = .range
        end.title = main.title; end.note = main.note
    }

    static func add(at position: CGFloat, to nodes: inout [TimelineNode], columns: TimelineColumns) -> UUID {
        var node = TimelineNode(x: 0)
        columns.place(&node, at: position)
        nodes.append(node)
        return node.id
    }

    /// Переносит событие. `end == nil` делает его коротким.
    static func move(_ id: UUID, start: CGFloat, end: CGFloat?, in nodes: inout [TimelineNode], columns: TimelineColumns) {
        guard let pair = TimelinePairs.split(nodes).first(where: { $0.main.id == id }) else { return }
        var main = pair.main
        columns.place(&main, at: start)
        nodes.removeAll { $0.id == pair.end?.id && $0.id != main.id }
        if let end {
            var tail = pair.end ?? TimelineNode(x: 0)
            columns.place(&tail, at: max(end, start))
            join(&main, &tail)
            nodes.append(tail)
        } else {
            main.linkedID = nil
            main.eventType = .instant
        }
        if let i = nodes.firstIndex(where: { $0.id == id }) { nodes[i] = main }
    }

    static func update(_ id: UUID, in nodes: inout [TimelineNode], _ change: (inout TimelineNode) -> Void) {
        guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
        change(&nodes[i])
        if let end = nodes[i].linkedID, let j = nodes.firstIndex(where: { $0.id == end }) {
            nodes[j].title = nodes[i].title
            nodes[j].note = nodes[i].note
        }
    }

    static func remove(_ id: UUID, from nodes: inout [TimelineNode]) {
        guard let pair = TimelinePairs.split(nodes).first(where: { $0.main.id == id }) else { return }
        nodes.removeAll { $0.id == id || $0.id == pair.end?.id }
    }
}

// MARK: - Перетаскивание

struct TimelineDrag: Equatable {
    enum Kind { case move, start, end }
    let eventID: UUID
    let kind: Kind
    /// Сдвиг в главах.
    var delta: CGFloat
}

// MARK: - Раскладка по рядам

struct TimelineRow: Identifiable {
    struct Item: Identifiable {
        let event: TimelineEvent
        let x: CGFloat
        let width: CGFloat
        let lane: Int
        var id: UUID { event.id }
    }

    let id: UUID
    let items: [Item]
    let y: CGFloat
    let height: CGFloat
}

enum TimelineLayout {
    static let chipHeight: CGFloat = 26
    static let laneStep: CGFloat = 32
    static let padding: CGFloat = 14
    static let minRowHeight: CGFloat = 74
    static let minRangeWidth: CGFloat = 44
    private static let gap: CGFloat = 6

    /// Ширина короткой метки: по тексту, но не шире главы.
    static func chipWidth(_ label: CGFloat, columnWidth: CGFloat) -> CGFloat {
        min(label, max(columnWidth * 0.9, 90))
    }

    /// Раскладывает события: пересекающиеся встают в соседние ряды, линия растёт по высоте.
    static func rows(_ tracks: [(id: UUID, events: [TimelineEvent])], columnWidth: CGFloat, limit: CGFloat,
                     drag: TimelineDrag? = nil, labelWidth: (String) -> CGFloat) -> [TimelineRow] {
        var y: CGFloat = 0
        return tracks.map { track in
            var laneEnds: [CGFloat] = []
            let measured = track.events.map { event -> (TimelineEvent, CGFloat) in
                let label = chipWidth(labelWidth(event.node.title), columnWidth: columnWidth)
                let event = drag?.eventID == event.id
                    ? moved(event, by: drag!, chip: label, columnWidth: columnWidth, limit: limit) : event
                let width = event.end.map { max(($0 - event.start) * columnWidth, minRangeWidth) } ?? label
                return (event, width)
            }
            let items = measured.sorted { ($0.0.start, $0.0.id.uuidString) < ($1.0.start, $1.0.id.uuidString) }
                .map { event, width -> TimelineRow.Item in
                    let x = event.start * columnWidth
                    let lane = laneEnds.firstIndex { $0 + gap <= x } ?? laneEnds.count
                    if lane == laneEnds.count { laneEnds.append(0) }
                    laneEnds[lane] = x + width
                    return TimelineRow.Item(event: event, x: x, width: width, lane: lane)
                }
            let lanes = CGFloat(max(laneEnds.count, 1))
            let height = max(minRowHeight, padding * 2 + lanes * laneStep - (laneStep - chipHeight))
            defer { y += height }
            return TimelineRow(id: track.id, items: items, y: y, height: height)
        }
    }

    /// Событие во время перетаскивания. Край, подтянутый почти к началу, делает его коротким.
    static func moved(_ event: TimelineEvent, by drag: TimelineDrag, chip: CGFloat,
                      columnWidth: CGFloat, limit: CGFloat) -> TimelineEvent {
        var event = event
        let last = limit - 0.001
        switch drag.kind {
        case .move:
            let length = (event.end ?? event.start) - event.start
            let start = min(max(event.start + drag.delta, 0), max(last - length, 0))
            event.start = start
            if event.end != nil { event.end = start + length }
        case .start:
            guard let end = event.end else { return event }
            event.start = min(max(event.start + drag.delta, 0), end)
        case .end:
            // У короткого события тянут за край самой метки
            let from = event.end ?? event.start + chip / columnWidth
            event.end = min(max(from + drag.delta, event.start), last)
        }
        if let end = event.end, drag.kind != .move, (end - event.start) * columnWidth < minRangeWidth { event.end = nil }
        return event
    }
}
