import SwiftUI
import SwiftData

// MARK: - Карточка события (справа от полотна)

struct TimelineEventPanel: View {
    let track: TimelineTrack
    let eventID: UUID
    let project: WritingProject
    let columns: TimelineColumns
    let links: TimelineLinks
    let onDelete: () -> Void
    let onClose: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var isPickingPerson = false
    @State private var isPickingPlace = false
    @FocusState private var isTitleFocused: Bool

    private var isScreenplay: Bool { project.type == .screenplay }

    var body: some View {
        let nodes = track.nodes
        if let event = TimelineEdit.events(in: nodes, columns: columns).first(where: { $0.id == eventID }) {
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    (track.title.isEmpty ? Text("Без названия") : Text(verbatim: track.title))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    ListHeaderButton(icon: "trash", help: "Удалить событие", action: onDelete)
                    ListHeaderButton(icon: "xmark", help: "Закрыть", action: onClose)
                }
                .padding(.leading, Theme.Spacing.m)
                .padding(.trailing, Theme.Spacing.s - 2)
                .padding(.top, TimelineMetrics.headerInset)
                .frame(height: TimelineMetrics.headerHeight)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Theme.Palette.border).frame(height: 1)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.l - Theme.Spacing.xxs) {
                        TextField("Название события", text: text(\.title), axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(.custom("Georgia", size: 20))
                            .foregroundStyle(Theme.Palette.textPrimary)
                            .focused($isTitleFocused)

                        columnSection(event)

                        VStack(alignment: .leading, spacing: 6) {
                            caption("Описание")
                            GrowingTextEditor(text: text(\.note), placeholder: "Заметки об этом событии...",
                                              minHeight: 22, font: .custom("Georgia", size: 14))
                                .padding(.leading, -5)
                        }

                        if isScreenplay {
                            roles(event.node)
                        } else {
                            characters(event.node)
                            places(event.node)
                        }
                    }
                    .padding(Theme.Spacing.m)
                }
            }
            .background(Theme.Palette.background)
            .onAppear { if event.node.title.isEmpty { isTitleFocused = true } }
        }
    }

    private func caption(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.callout.weight(.medium))
            .foregroundStyle(Theme.Palette.textSecondary)
    }

    // MARK: Глава

    /// Глава события; у длинного — первая и последняя.
    @ViewBuilder
    private func columnSection(_ event: TimelineEvent) -> some View {
        let first = Int(event.start), last = event.end.map { Int($0) } ?? first
        let indices = (first == last ? [first] : [first, last]).filter { $0 < columns.count }
        VStack(alignment: .leading, spacing: 6) {
            caption(indices.count > 1 ? (isScreenplay ? "Сцены" : "Главы") : (isScreenplay ? "Сцена" : "Глава"))
            if indices.isEmpty {
                Text(isScreenplay ? "Без сцены" : "Без главы")
                    .font(.callout)
                    .foregroundStyle(Theme.Palette.textSecondary.opacity(0.7))
            } else {
                FlowLayout {
                    ForEach(indices, id: \.self) { i in
                        LinkChip(number: i + 1, title: columns.items[i].title,
                                 onOpen: { links.openColumn(columns.items[i].id) }, onRemove: nil)
                    }
                }
            }
        }
    }

    // MARK: Связи

    private func characters(_ node: TimelineNode) -> some View {
        let all = (project.characters ?? []).sorted { $0.createdAt < $1.createdAt }
        return linkSection(
            title: "Персонажи", addHelp: "Добавить персонажа", pickTitle: "Выберите персонажа",
            emptyText: "Персонажей не добавлено", isPicking: $isPickingPerson, ids: \.characterIDs, node: node,
            options: all.map { LinkOption(id: $0.id, title: $0.name, detail: $0.role) }
        ) { id in
            if let person = all.first(where: { $0.id == id }) { links.openCharacter(person) }
        }
    }

    private func roles(_ node: TimelineNode) -> some View {
        let all = (project.screenRoles ?? []).sorted { $0.createdAt < $1.createdAt }
        return linkSection(
            title: "Роли", addHelp: "Добавить роль", pickTitle: "Выберите роль",
            emptyText: "Ролей не добавлено", isPicking: $isPickingPerson, ids: \.roleIDs, node: node,
            options: all.map { LinkOption(id: $0.id, title: $0.name, detail: $0.role) }
        ) { id in
            if let role = all.first(where: { $0.id == id }) { links.openRole(role) }
        }
    }

    private func places(_ node: TimelineNode) -> some View {
        let all = project.worldBuilding?.locations ?? []
        return linkSection(
            title: "Локации", addHelp: "Добавить локацию", pickTitle: "Выберите локацию",
            emptyText: "Локаций не добавлено", isPicking: $isPickingPlace, ids: \.locationIDs, node: node,
            options: all.map(WorldEntry.init).sortedByName.map(LinkOption.init)
        ) { id in
            if let place = all.first(where: { $0.id == id }) { links.openWorld(.location(place)) }
        }
    }

    private func linkSection(title: LocalizedStringKey, addHelp: LocalizedStringKey, pickTitle: LocalizedStringKey,
                             emptyText: LocalizedStringKey, isPicking: Binding<Bool>,
                             ids: WritableKeyPath<TimelineNode, [UUID]>, node: TimelineNode,
                             options: [LinkOption], onOpen: @escaping (UUID) -> Void) -> some View {
        let linked = options.filter { node[keyPath: ids].contains($0.id) }
        let available = options.filter { !node[keyPath: ids].contains($0.id) }

        return ProfileLinksSection(title: title, addHelp: addHelp, canAdd: !available.isEmpty,
                                   isPicking: isPicking, emptyText: linked.isEmpty ? emptyText : nil) {
            FlowLayout {
                ForEach(linked) { option in
                    LinkChip(title: option.title, hint: option.detail, onOpen: { onOpen(option.id) }) {
                        update { $0[keyPath: ids].removeAll { $0 == option.id } }
                    }
                }
            }
        } picker: {
            LinkPicker(title: pickTitle, options: available) { id in
                update { $0[keyPath: ids].append(id) }
                isPicking.wrappedValue = false
            }
        }
    }

    // MARK: Правки

    private func text(_ field: WritableKeyPath<TimelineNode, String>) -> Binding<String> {
        Binding(
            get: { track.nodes.first { $0.id == eventID }?[keyPath: field] ?? "" },
            set: { new in update { $0[keyPath: field] = new } }
        )
    }

    private func update(_ change: (inout TimelineNode) -> Void) {
        var nodes = track.nodes
        TimelineEdit.update(eventID, in: &nodes, change)
        track.nodes = nodes
        DeferredSave.schedule(modelContext)
    }
}
