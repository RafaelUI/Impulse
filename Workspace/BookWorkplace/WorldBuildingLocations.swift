import SwiftUI
import SwiftData
import PhotosUI

// MARK: - Карточка локации

struct WorldLocationCard: View {
    @Bindable var location: WorldLocation
    var project: WritingProject
    var onOpen: (WorldPage) -> Void
    var onChapterTap: (Chapter) -> Void
    var onCharacterTap: (Character) -> Void
    var onOpenEvent: (UUID) -> Void

    @State private var photoItem: PhotosPickerItem? = nil
    /// Раньше организации записывали сюда текстом. Поле показываем, только если в нём что-то есть.
    @State private var showsOrganizationNotes: Bool
    @State private var isPickingPerson = false
    @State private var isPickingChapter = false
    @State private var isPickingEvent = false

    init(location: WorldLocation, project: WritingProject, onOpen: @escaping (WorldPage) -> Void,
         onChapterTap: @escaping (Chapter) -> Void, onCharacterTap: @escaping (Character) -> Void,
         onOpenEvent: @escaping (UUID) -> Void) {
        self.location = location
        self.project = project
        self.onOpen = onOpen
        self.onChapterTap = onChapterTap
        self.onCharacterTap = onCharacterTap
        self.onOpenEvent = onOpenEvent
        _showsOrganizationNotes = State(initialValue: !location.organizations.isEmpty)
    }

    private var all: [WorldLocation] { project.worldBuilding?.locations ?? [] }

    var body: some View {
        ProfilePage {
            header

            ProfileTextSection(title: "Краткое описание", text: $location.shortDescription,
                               placeholder: "Одним абзацем — что это за место...")
            ProfileTextSection(title: "Атмосфера", text: $location.atmosphere,
                               placeholder: "Настроение, запахи, звук, ощущение...")
            ProfileTextSection(title: "География", text: $location.geography,
                               placeholder: "Рельеф, климат, особенности местности...")
            ProfileTextSection(title: "Артефакты", text: $location.artifacts,
                               placeholder: "Артефакты локации...")
            if showsOrganizationNotes {
                ProfileTextSection(title: "Заметки об организациях", text: $location.organizations,
                                   placeholder: "Организации, связанные с локацией...")
            }

            Rectangle().fill(Theme.Palette.border).frame(height: 1)

            NestingSections(id: location.id, entries: all.map(WorldEntry.init), pickTitle: "Выберите локацию",
                            onOpen: onOpen) { child, parent in
                all.first { $0.id == child }?.parentID = parent
            }

            persons
            OrganizationLinksSection(world: project.worldBuilding, ids: \.locationIDs, id: location.id, onOpen: onOpen)
            chapters
            events
        }
        .profileMenu(photo: $location.photoData, deleteTitle: "Удалить локацию", deleteQuestion: "Удалить локацию?") {
            let children = all.filter { $0.parentID == location.id }
            children.forEach { $0.parentID = location.parentID }
            WorldTrash.delete(location, name: location.name, type: .location, children: children.map(\.id), lines: [
                ("Тип", location.type), ("Описание", location.shortDescription),
                ("Атмосфера", location.atmosphere), ("География", location.geography),
                ("Информация", location.info), ("Артефакты", location.artifacts),
                ("Организации", location.organizations), ("События", location.events)
            ], project: project) { onOpen(.overview) }
        }
        .onChange(of: photoItem) { _, item in
            Task {
                if let data = try? await item?.loadTransferable(type: Data.self) { location.photoData = data }
            }
        }
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.l - Theme.Spacing.xxs) {
            ProfilePhoto(photoData: location.photoData, name: location.name,
                         icon: "mappin.and.ellipse", selection: $photoItem)

            VStack(alignment: .leading, spacing: 6) {
                TextField("Название локации", text: $location.name)
                    .font(.custom("Georgia", size: 28))
                    .foregroundStyle(Theme.Palette.textPrimary)
                TextField("Тип (город, лес, планета...)", text: $location.type)
                    .font(.body)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            .textFieldStyle(.plain)
        }
        .padding(.bottom, Theme.Spacing.xxs)
    }

    // MARK: Персонажи

    private var persons: some View {
        let ids = Set((location.characters ?? []).map(\.id))
        let people = (project.characters ?? []).sorted { $0.createdAt < $1.createdAt }
        let linked = people.filter { ids.contains($0.id) }
        let available = people.filter { !ids.contains($0.id) }

        return ProfileLinksSection(title: "Персонажи", addHelp: "Добавить персонажа",
                                   canAdd: !available.isEmpty, isPicking: $isPickingPerson,
                                   emptyText: linked.isEmpty ? "Персонажей не добавлено" : nil) {
            FlowLayout {
                ForEach(linked, id: \.id) { person in
                    LinkChip(title: person.name, hint: person.role, onOpen: { onCharacterTap(person) }) {
                        location.characters?.removeAll { $0.id == person.id }
                    }
                }
            }
        } picker: {
            LinkPicker(title: "Выберите персонажа", options: available.map {
                LinkOption(id: $0.id, title: $0.name, detail: $0.role)
            }) { id in
                if let person = people.first(where: { $0.id == id }) {
                    location.characters = (location.characters ?? []) + [person]
                }
                isPickingPerson = false
            }
        }
    }

    // MARK: Главы

    private var chapters: some View {
        let ids = Set((location.chapters ?? []).map(\.id))
        let ordered = (project.chapters ?? []).sorted { $0.orderIndex < $1.orderIndex }
        let linked = ordered.enumerated().filter { ids.contains($0.element.id) }
        let available = ordered.filter { !ids.contains($0.id) }

        return ProfileLinksSection(title: "Главы", addHelp: "Добавить главу",
                                   canAdd: !available.isEmpty, isPicking: $isPickingChapter,
                                   emptyText: linked.isEmpty ? "Глав не добавлено" : nil) {
            FlowLayout {
                ForEach(linked, id: \.element.id) { index, chapter in
                    LinkChip(number: index + 1, title: chapter.title, onOpen: { onChapterTap(chapter) }) {
                        location.chapters?.removeAll { $0.id == chapter.id }
                    }
                }
            }
        } picker: {
            LinkPicker(title: "Выберите главу", options: available.map {
                LinkOption(id: $0.id, title: $0.title, detail: "")
            }) { id in
                if let chapter = ordered.first(where: { $0.id == id }) {
                    location.chapters = (location.chapters ?? []) + [chapter]
                }
                isPickingChapter = false
            }
        }
    }

    // MARK: События

    private var events: some View {
        let linked = LinkedTrack.list(in: project) { $0.locationIDs.contains(location.id) }
        let available = LinkedTrack.list(in: project) { !$0.locationIDs.contains(location.id) }

        return ProfileLinksSection(title: "События", addHelp: "Добавить событие",
                                   canAdd: !available.isEmpty, isPicking: $isPickingEvent,
                                   emptyText: linked.isEmpty ? "Событий не добавлено" : nil) {
            LinkedTracksView(tracks: linked, onOpen: onOpenEvent) { track, node in
                setLinked(false, node.id, in: track)
            }
        } picker: {
            LinkPicker(title: "Выберите событие", options: available.flatMap { item in
                item.nodes.map { LinkOption(id: $0.id, title: $0.title, detail: item.track.title) }
            }) { id in
                if let item = available.first(where: { $0.nodes.contains { $0.id == id } }) {
                    setLinked(true, id, in: item.track)
                }
                isPickingEvent = false
            }
        }
    }

    private func setLinked(_ isLinked: Bool, _ nodeID: UUID, in track: TimelineTrack) {
        var nodes = track.nodes
        guard let index = nodes.firstIndex(where: { $0.id == nodeID }) else { return }
        nodes[index].locationIDs.removeAll { $0 == location.id }
        if isLinked { nodes[index].locationIDs.append(location.id) }
        track.nodes = nodes
        try? track.modelContext?.save()
    }
}
