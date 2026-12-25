import SwiftUI
import SwiftData

// MARK: - Таймлайн: список линий, полотно, карточка события

/// Куда ведут переходы с таймлайна.
struct TimelineLinks {
    /// Глава или сцена.
    var openColumn: (UUID) -> Void = { _ in }
    var openCharacter: (Character) -> Void = { _ in }
    var openRole: (ScreenRole) -> Void = { _ in }
    var openWorld: (WorldPage) -> Void = { _ in }
}

struct TimelineWorkspaceView: View {
    @Bindable var project: WritingProject
    /// Открытое событие. Задаётся и снаружи: переходом из карточки персонажа или места.
    @Binding var selection: UUID?
    let leadingDivider: Bool
    let links: TimelineLinks

    @Environment(\.modelContext) private var modelContext

    @State private var scale: CGFloat = 1
    @State private var drag: TimelineDrag? = nil
    @State private var scroll = TimelineScroll()
    @State private var position = ScrollPosition()

    @State private var isAddingTrack = false
    @State private var renaming: TimelineTrack? = nil
    @State private var newTitle = ""
    @State private var deletingTrack: TimelineTrack? = nil
    @State private var deletingEvent: UUID? = nil

    private var isScreenplay: Bool { project.type == .screenplay }

    static func columnItems(of project: WritingProject) -> [TimelineColumnItem] {
        project.type == .screenplay
            ? (project.scenes ?? []).sorted { $0.orderIndex < $1.orderIndex }.map { TimelineColumnItem(id: $0.id, title: $0.title) }
            : (project.chapters ?? []).sorted { $0.orderIndex < $1.orderIndex }.map { TimelineColumnItem(id: $0.id, title: $0.title) }
    }

    private var tracks: [TimelineTrack] {
        (project.timelineTracks ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }

    var body: some View {
        let tracks = tracks
        let nodes = tracks.map(\.nodes)
        let columns = TimelineColumns(Self.columnItems(of: project), tracks: nodes)
        let data = zip(tracks, nodes).map { (id: $0.id, events: TimelineEdit.events(in: $1, columns: columns)) }
        let count = CGFloat(columns.count)
        let showsOrphans = columns.count == 0 || data.contains { $0.events.contains { max($0.start, $0.end ?? 0) >= count } }
        let columnWidth = 260 * scale
        let limit = count + (showsOrphans ? 1 : 0)
        let rows = TimelineLayout.rows(data, columnWidth: columnWidth, limit: limit,
                                       drag: drag, labelWidth: TimelineMetrics.labelWidth)

        HStack(spacing: 0) {
            trackList(rows)
                .listPanel(backdrop: Theme.Palette.editor, leadingDivider: leadingDivider)
                // Уехавшие влево главы обрезаны, но ловили бы нажатия поверх списка
                .contentShape(Rectangle())
                .zIndex(1)

            VStack(spacing: 0) {
                TimelineHeader(columns: columns, columnWidth: columnWidth,
                               orphanTitle: showsOrphans ? (isScreenplay ? "Без сцены" : "Без главы") : nil,
                               scroll: scroll, onOpen: links.openColumn, onMove: moveColumn)

                TimelineCanvas(
                    rows: rows, columns: columns, columnWidth: columnWidth, showsOrphans: showsOrphans,
                    scroll: scroll, position: $position, selection: $selection, drag: $drag,
                    onCreate: { create(in: $0, at: $1, columns: columns) },
                    onDrop: { drop($0, columns: columns, columnWidth: columnWidth, limit: limit) },
                    onNudge: { nudge($0, rows: rows, columns: columns) },
                    onShorten: { shorten($0, rows: rows, columns: columns) },
                    onDelete: { deletingEvent = $0 }
                )
                .overlay(alignment: .bottom) {
                    footer(eventCount: rows.reduce(0) { $0 + $1.items.count }, columnCount: limit)
                }
            }
            .background(Theme.Palette.editor)

            if let id = selection, let track = track(of: id) {
                Rectangle().fill(Theme.Palette.border).frame(width: 1)
                TimelineEventPanel(track: track, eventID: id, project: project, columns: columns, links: links,
                                   onDelete: { deletingEvent = id }, onClose: { selection = nil })
                    .id(id)
                    .frame(width: 300)
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeOut(duration: 0.2), value: selection == nil)
        .onAppear { TimelineEdit.normalize(project, columns: Self.columnItems(of: project)) }
        .onChange(of: scale) { old, new in keepCenter(from: old, to: new) }
        .task(id: selection) {
            // Ждём, пока появится полотно или сдвинется карточка справа
            try? await Task.sleep(for: .milliseconds(260))
            if !Task.isCancelled { reveal(selection, rows: rows) }
        }
        .alert("Удалить событие?", isPresented: isPresented($deletingEvent)) {
            Button("Удалить", role: .destructive) { deletingEvent.map(deleteEvent) }
            Button("Отмена", role: .cancel) { }
        }
        .alert("Удалить линию?", isPresented: isPresented($deletingTrack)) {
            Button("Удалить", role: .destructive) { deletingTrack.map(deleteTrack) }
            Button("Отмена", role: .cancel) { }
        } message: {
            Text("\(deletingTrack?.eventNodes.count ?? 0) событий")
        }
    }

    private func isPresented<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    // MARK: Список линий

    private func trackList(_ rows: [TimelineRow]) -> some View {
        VStack(spacing: 0) {
            ListHeader(title: "Линии") {
                ListHeaderButton(icon: "plus", foreground: Theme.Palette.accent, help: "Новая линия") {
                    isAddingTrack = true
                }
                .popover(isPresented: $isAddingTrack, arrowEdge: .bottom) {
                    NewItemForm(title: "Новая линия", placeholder: "Название линии",
                                onCancel: { isAddingTrack = false }) { title in
                        addTrack(title)
                        isAddingTrack = false
                    }
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.Palette.border).frame(height: 1)
            }
            .background(Theme.Palette.background)
            .contentShape(Rectangle())
            .zIndex(1)

            if rows.isEmpty {
                EmptyStateView(icon: "calendar.day.timeline.left", title: "Линий пока нет", hint: "Нажмите «+» чтобы добавить")
            } else {
                // Едет вместе с полотном, поэтому своей прокрутки нет
                Color.clear
                    .overlay(alignment: .top) {
                        TimelineTrackRows(rows: rows, scroll: scroll, onMove: moveTrack) { row in
                            if let track = tracks.first(where: { $0.id == row.id }) { trackRow(track, row) }
                        }
                    }
                    .clipped()
            }
        }
        .popover(isPresented: isPresented($renaming)) { renameForm }
    }

    private func trackRow(_ track: TimelineTrack, _ row: TimelineRow) -> some View {
        TimelineTrackRow(title: track.title, count: row.items.count) {
            Button("Новое событие") { createInView(track.id) }
            Button("Переименовать") {
                newTitle = track.title
                renaming = track
            }
            Divider()
            Button("Удалить линию", role: .destructive) { deletingTrack = track }
        }
        .frame(height: row.height)
    }

    private var renameForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Переименовать линию")
                .font(.headline)
                .foregroundStyle(Theme.Palette.textPrimary)
            TextField("Название линии", text: $newTitle)
                .textFieldStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(width: 220)
                .glassEffect(in: .rect(cornerRadius: 8))
                .onSubmit(rename)
            HStack {
                Button("Отмена") { renaming = nil }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.Palette.textSecondary)
                Spacer()
                Button("Сохранить", action: rename)
                    .buttonStyle(.borderedProminent)
                    .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
    }

    // MARK: Низ полотна

    private func footer(eventCount: Int, columnCount: CGFloat) -> some View {
        // 40 — запас справа от последней главы
        let fit = min(max((scroll.viewport.width - 40) / (max(columnCount, 1) * 260), 0.03), 4)
        return HStack {
            // Подсказка нужна, пока человек не создал первые события
            if !tracks.isEmpty && eventCount < 3 {
                Text("Двойной клик на линии создаёт событие")
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            Spacer()
            TimelineScaleSlider(scale: $scale, fit: fit)
        }
        .padding(Theme.Spacing.s)
    }

    // MARK: Прокрутка

    /// При смене масштаба середина экрана остаётся на месте.
    private func keepCenter(from old: CGFloat, to new: CGFloat) {
        let half = scroll.viewport.width / 2
        let x = max((scroll.offset.x + half) * new / old - half, 0)
        position.scrollTo(x: x, y: scroll.offset.y)
    }

    private func reveal(_ id: UUID?, rows: [TimelineRow]) {
        for row in rows {
            guard let item = row.items.first(where: { $0.id == id }) else { continue }
            let y = row.y + TimelineLayout.padding + CGFloat(item.lane) * TimelineLayout.laneStep
            let frame = CGRect(x: item.x, y: y, width: min(item.width, 160), height: TimelineLayout.chipHeight)
            let visible = CGRect(origin: scroll.offset, size: scroll.viewport)
            guard !visible.contains(frame) else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                position.scrollTo(x: max(frame.midX - visible.width / 2, 0), y: max(frame.midY - visible.height / 2, 0))
            }
            return
        }
    }

    // MARK: События

    private func track(of id: UUID) -> TimelineTrack? {
        tracks.first { $0.eventNodes.contains { $0.id == id } }
    }

    private func edit(_ track: TimelineTrack?, _ change: (inout [TimelineNode]) -> Void) {
        guard let track else { return }
        var nodes = track.nodes
        change(&nodes)
        track.nodes = nodes
        DeferredSave.schedule(modelContext)
    }

    private func create(in trackID: UUID, at position: CGFloat, columns: TimelineColumns) {
        edit(tracks.first { $0.id == trackID }) {
            selection = TimelineEdit.add(at: position, to: &$0, columns: columns)
        }
    }

    /// Из меню линии: ставим событие в середину того, что видно.
    private func createInView(_ trackID: UUID) {
        let columns = TimelineColumns(Self.columnItems(of: project), tracks: tracks.map(\.nodes))
        let middle = (scroll.offset.x + scroll.viewport.width / 2) / (260 * scale)
        create(in: trackID, at: min(middle, max(CGFloat(columns.count) - 0.5, 0)), columns: columns)
    }

    private func move(_ id: UUID, start: CGFloat, end: CGFloat?, columns: TimelineColumns) {
        edit(track(of: id)) { TimelineEdit.move(id, start: start, end: end, in: &$0, columns: columns) }
    }

    private func drop(_ drag: TimelineDrag, columns: TimelineColumns, columnWidth: CGFloat, limit: CGFloat) {
        guard let track = track(of: drag.eventID),
              let event = TimelineEdit.events(in: track.nodes, columns: columns).first(where: { $0.id == drag.eventID })
        else { return }
        let moved = TimelineLayout.moved(event, by: drag, columnWidth: columnWidth, limit: limit)
        move(event.id, start: moved.start, end: moved.end, columns: columns)
    }

    private func event(_ id: UUID?, in rows: [TimelineRow]) -> TimelineEvent? {
        rows.lazy.flatMap(\.items).first { $0.id == id }?.event
    }

    private func nudge(_ delta: CGFloat, rows: [TimelineRow], columns: TimelineColumns) {
        guard let event = event(selection, in: rows) else { return }
        let limit = CGFloat(columns.count) + (event.start >= CGFloat(columns.count) ? 1 : 0)
        let moved = TimelineLayout.moved(event, by: TimelineDrag(eventID: event.id, kind: .move, delta: delta),
                                         columnWidth: 1, limit: max(limit, 1))
        move(event.id, start: moved.start, end: moved.end, columns: columns)
    }

    private func shorten(_ id: UUID, rows: [TimelineRow], columns: TimelineColumns) {
        guard let event = event(id, in: rows) else { return }
        move(id, start: event.start, end: nil, columns: columns)
    }

    private func deleteEvent(_ id: UUID) {
        guard let track = track(of: id), let node = track.eventNodes.first(where: { $0.id == id }) else { return }
        if selection == id { selection = nil }
        // Пустое событие возвращать незачем
        if !node.title.isEmpty || !node.note.isEmpty || node.hasLinks {
            let pair = TimelinePairs.split(track.nodes).first { $0.main.id == id }
            trash(.timelineEvent, title: node.title, text: describe(node, line: track.title),
                  payload: TrashPayload(nodes: [pair?.main, pair?.end].compactMap { $0 }, of: track))
        }
        edit(track) { TimelineEdit.remove(id, from: &$0) }
    }

    // MARK: Линии

    private func addTrack(_ title: String) {
        // Не count: после удаления линии он может совпасть с номером существующей
        let next = (tracks.map(\.orderIndex).max() ?? -1) + 1
        let track = TimelineTrack(title: title, orderIndex: next)
        modelContext.insert(track)
        project.timelineTracks = (project.timelineTracks ?? []) + [track]
        try? modelContext.save()
    }

    private func moveTrack(_ index: Int, to target: Int) {
        for (i, track) in tracks.moving(index, to: target).enumerated() { track.orderIndex = i }
        try? modelContext.save()
    }

    /// Переставляет главы самой книги (или сцены сценария): события едут вместе с ними.
    private func moveColumn(_ index: Int, to target: Int) {
        if isScreenplay {
            let scenes = (project.scenes ?? []).sorted { $0.orderIndex < $1.orderIndex }.moving(index, to: target)
            for (i, scene) in scenes.enumerated() { scene.orderIndex = i }
        } else {
            let chapters = (project.chapters ?? []).sorted { $0.orderIndex < $1.orderIndex }.moving(index, to: target)
            for (i, chapter) in chapters.enumerated() { chapter.orderIndex = i }
        }
        TimelineEdit.normalize(project, columns: Self.columnItems(of: project))
        try? modelContext.save()
    }

    private func rename() {
        let title = newTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        renaming?.title = title
        try? modelContext.save()
        renaming = nil
    }

    private func deleteTrack(_ track: TimelineTrack) {
        let events = track.eventNodes
        if events.contains(where: { $0.id == selection }) { selection = nil }
        trash(.timelineTrack, title: track.title,
              text: events.map { describe($0, line: nil) }.joined(separator: "\n\n——\n\n"),
              payload: TrashPayload(track))
        modelContext.delete(track)
        try? modelContext.save()
    }

    // MARK: Корзина

    private func trash(_ type: TrashItemType, title: String, text: String, payload: TrashPayload) {
        Trash.put(type, title: title.isEmpty ? "Без названия" : title, text: text,
                  payload: payload, project: project, in: modelContext)
    }

    private func describe(_ node: TimelineNode, line: String?) -> String {
        let people = (project.characters ?? []).filter { node.characterIDs.contains($0.id) }.map(\.name)
        let roles = (project.screenRoles ?? []).filter { node.roleIDs.contains($0.id) }.map(\.name)
        let places = (project.worldBuilding?.locations ?? []).filter { node.locationIDs.contains($0.id) }.map(\.name)
        var lines = ["Событие: \(node.title.isEmpty ? "Без названия" : node.title)"]
        if let line { lines.append("Линия: \(line)") }
        if !people.isEmpty { lines.append("Персонажи: \(people.joined(separator: ", "))") }
        if !roles.isEmpty  { lines.append("Роли: \(roles.joined(separator: ", "))") }
        if !places.isEmpty { lines.append("Локации: \(places.joined(separator: ", "))") }
        if !node.note.isEmpty { lines.append("\n\(node.note)") }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Линии в списке

private struct TimelineTrackRows<Row: View>: View {
    let rows: [TimelineRow]
    let scroll: TimelineScroll
    /// Линию перетащили: номер и новое место.
    let onMove: (Int, Int) -> Void
    @ViewBuilder let row: (TimelineRow) -> Row

    @State private var reorder: TimelineReorder? = nil

    private var sizes: [CGFloat] { rows.map(\.height) }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, item in
                let isMoving = reorder?.index == i
                row(item)
                    .background(isMoving ? Theme.Palette.surface : Color.clear)
                    .opacity(isMoving ? 0.9 : 1)
                    .offset(y: isMoving ? reorder!.shift : 0)
                    .zIndex(isMoving ? 1 : 0)
                    .gesture(
                        DragGesture(minimumDistance: 6, coordinateSpace: .global)
                            .onChanged { reorder = TimelineReorder(index: i, shift: $0.translation.height) }
                            .onEnded {
                                let target = TimelineReorder(index: i, shift: $0.translation.height).target(sizes: sizes)
                                reorder = nil
                                if target != i { onMove(i, target) }
                            }
                    )
            }
        }
        .overlay(alignment: .top) {
            if let reorder, reorder.target(sizes: sizes) != reorder.index {
                Capsule()
                    .fill(Theme.Palette.accent)
                    .frame(height: 3)
                    .padding(.horizontal, Theme.Spacing.xs)
                    .offset(y: reorder.insertion(sizes: sizes) - 1.5)
            }
        }
        .offset(y: -scroll.offset.y)
    }
}

private struct TimelineTrackRow<MenuItems: View>: View {
    let title: String
    let count: Int
    @ViewBuilder let menu: MenuItems

    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.xs) {
            VStack(alignment: .leading, spacing: 2) {
                (title.isEmpty ? Text("Без названия") : Text(verbatim: title))
                    .font(.body)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(2)
                Text("\(count) событий")
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            Spacer(minLength: 0)
            Menu { menu } label: {
                GlassToolbarIcon("ellipsis", size: 24, iconSize: 12, foreground: Theme.Palette.textSecondary, glass: false)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(isHovered ? 1 : 0)
            .help("Ещё")
        }
        .padding(.leading, Theme.Spacing.m)
        .padding(.trailing, Theme.Spacing.s)
        .padding(.top, Theme.Spacing.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.Palette.border.opacity(0.6)).frame(height: 1)
        }
        .onHover { isHovered = $0 }
        .contextMenu { menu }
        .help(Text(verbatim: title))
    }
}
