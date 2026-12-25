import SwiftUI
import SwiftData
import ImageIO
import UniformTypeIdentifiers

// MARK: - Правая часть «Мироустройства»

struct WorldDetailView: View {
    var project: WritingProject
    @Binding var page: WorldPage
    var onChapterTap: (Chapter) -> Void
    var onCharacterTap: (Character) -> Void
    var onOpenEvent: (UUID) -> Void

    var body: some View {
        Group {
            switch page {
            case .overview:
                if let world = project.worldBuilding {
                    WorldOverviewCard(world: world, onOpen: { page = $0 })
                } else {
                    Theme.Palette.background
                }
            case .location(let location):
                WorldLocationCard(location: location, project: project, onOpen: { page = $0 },
                                  onChapterTap: onChapterTap, onCharacterTap: onCharacterTap,
                                  onOpenEvent: onOpenEvent)
            case .organization(let item):
                OrganizationCard(item: item, project: project, onOpen: { page = $0 },
                                 onCharacterTap: onCharacterTap)
            case .law(let item):
                LawCard(item: item, project: project, onOpen: { page = $0 })
            case .resource(let item):
                ResourceCard(item: item, project: project, onOpen: { page = $0 })
            case .idea(let item):
                IdeaCard(item: item, project: project, onOpen: { page = $0 })
            }
        }
        // Каждая запись — новая карточка: прокрутка и выбор фото не остаются от предыдущей
        .id(page.id)
    }
}

// MARK: - Обзор мира

struct WorldOverviewCard: View {
    @Bindable var world: WorldBuilding
    var onOpen: (WorldPage) -> Void
    @Environment(\.modelContext) private var modelContext
    @State private var adding: WorldSection? = nil

    /// Карту сохраняем уменьшенной: она лежит в базе и уходит в iCloud.
    private var map: Binding<Data?> {
        Binding(get: { world.mapImageData },
                set: { world.mapImageData = $0.map { ImageFile.downscaled($0, maxSide: 3000) } })
    }

    private var filled: [WorldSection] { WorldSection.allCases.filter { !$0.entries(in: world).isEmpty } }
    private var empty: [WorldSection]  { WorldSection.allCases.filter { $0.entries(in: world).isEmpty } }

    private func isAdding(_ section: WorldSection) -> Binding<Bool> {
        Binding(get: { adding == section }, set: { adding = $0 ? section : nil })
    }

    private func form(_ section: WorldSection) -> some View {
        NewItemForm(title: section.itemTitle, placeholder: "Название", onCancel: { adding = nil }) { name in
            adding = nil
            onOpen(section.create(name, in: world, context: modelContext))
        }
    }

    var body: some View {
        ProfilePage {
            Text("Обзор мира")
                .font(.custom("Georgia", size: 28))
                .foregroundStyle(Theme.Palette.textPrimary)

            WorldMap(data: world.mapImageData) { map.wrappedValue = $0 }

            ProfileTextSection(title: "Описание", text: $world.mapDescription,
                               placeholder: "О чём этот мир, одним абзацем...")

            Rectangle().fill(Theme.Palette.border).frame(height: 1)

            ForEach(filled) { section in
                ProfileLinksSection(title: section.title, addHelp: section.itemTitle, canAdd: true,
                                    isPicking: isAdding(section), emptyText: nil) {
                    FlowLayout {
                        ForEach(section.entries(in: world)) { entry in
                            LinkChip(title: entry.name, hint: entry.detail,
                                     onOpen: { onOpen(entry.page) }, onRemove: nil)
                        }
                    }
                } picker: {
                    form(section)
                }
            }

            // Пустые разделы не показываем: вместо каждого — кнопка создания первой записи
            if !empty.isEmpty {
                FlowLayout {
                    ForEach(empty) { section in
                        AddChip(title: section.itemTitle) { adding = section }
                            .popover(isPresented: isAdding(section), arrowEdge: .bottom) { form(section) }
                    }
                }
            }
        }
        .profileMenu(photo: map, removePhotoTitle: "Удалить карту")
    }
}

private struct WorldMap: View {
    let data: Data?
    let onPick: (Data) -> Void

    @State private var image: NSImage? = nil
    @State private var isHovered = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
    }

    var body: some View {
        Group {
            if data != nil {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 460)
                        .clipShape(shape)
                        .overlay(shape.strokeBorder(Theme.Palette.border, lineWidth: 1))
                        .accessibilityLabel(Text("Карта мира"))
                } else {
                    Color.clear.frame(height: 170)
                }
            } else {
                Button { ImageFile.open(onPick) } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "map")
                            .font(.title2)
                            .foregroundStyle(Theme.Palette.accent)
                        Text("Добавить карту")
                            .font(.callout)
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 170)
                    .background(Theme.Palette.surface, in: shape)
                    .overlay(shape.strokeBorder(isHovered ? Theme.Palette.accent.opacity(0.4) : Theme.Palette.border, lineWidth: 1))
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
            }
        }
        .frame(maxWidth: .infinity)
        // Один раз на картинку, а не на каждую букву описания под ней
        .task(id: data) { image = data.flatMap(NSImage.init(data:)) }
    }
}

// MARK: - Организация

private struct OrganizationCard: View {
    @Bindable var item: WorldStructure
    var project: WritingProject
    var onOpen: (WorldPage) -> Void
    var onCharacterTap: (Character) -> Void

    @State private var isPickingPerson = false
    @State private var isPickingPlace = false

    private var all: [WorldStructure] { project.worldBuilding?.structures ?? [] }

    var body: some View {
        ProfilePage {
            WorldEntryHeader(icon: WorldSection.organizations.icon, name: $item.name,
                             detail: $item.type, detailPlaceholder: "Тип (власть, орден, предприятие...)")

            ProfileTextSection(title: "Описание", text: $item.details,
                               placeholder: "Чем занимается и как устроена...")

            Rectangle().fill(Theme.Palette.border).frame(height: 1)

            NestingSections(id: item.id, entries: all.map(WorldEntry.init), pickTitle: "Выберите организацию",
                            onOpen: onOpen) { child, parent in
                all.first { $0.id == child }?.parentID = parent
            }

            persons
            places
        }
        .profileMenu(deleteTitle: "Удалить запись", deleteQuestion: "Удалить запись?") {
            let children = all.filter { $0.parentID == item.id }
            children.forEach { $0.parentID = item.parentID }
            WorldTrash.delete(item, name: item.name, children: children.map(\.id), lines: [
                ("Тип", item.type), ("Описание", item.details)
            ], project: project) { onOpen(.overview) }
        }
    }

    private var persons: some View {
        let people = (project.characters ?? []).sorted { $0.createdAt < $1.createdAt }
        let ids = Set(item.characterIDs)
        let linked = people.filter { ids.contains($0.id) }
        let available = people.filter { !ids.contains($0.id) }

        return ProfileLinksSection(title: "Персонажи", addHelp: "Добавить персонажа",
                                   canAdd: !available.isEmpty, isPicking: $isPickingPerson,
                                   emptyText: linked.isEmpty ? "Персонажей не добавлено" : nil) {
            FlowLayout {
                ForEach(linked, id: \.id) { person in
                    LinkChip(title: person.name, hint: person.role, onOpen: { onCharacterTap(person) }) {
                        item.characterIDs.removeAll { $0 == person.id }
                    }
                }
            }
        } picker: {
            LinkPicker(title: "Выберите персонажа", options: available.map {
                LinkOption(id: $0.id, title: $0.name, detail: $0.role)
            }) { id in
                item.characterIDs.append(id)
                isPickingPerson = false
            }
        }
    }

    private var places: some View {
        let entries = (project.worldBuilding?.locations ?? []).map(WorldEntry.init).sortedByName
        let ids = Set(item.locationIDs)
        let linked = entries.filter { ids.contains($0.id) }
        let available = entries.filter { !ids.contains($0.id) }

        return ProfileLinksSection(title: "Локации", addHelp: "Добавить локацию",
                                   canAdd: !available.isEmpty, isPicking: $isPickingPlace,
                                   emptyText: linked.isEmpty ? "Локаций не добавлено" : nil) {
            FlowLayout {
                ForEach(linked) { place in
                    LinkChip(title: place.name, hint: place.detail, onOpen: { onOpen(place.page) }) {
                        item.locationIDs.removeAll { $0 == place.id }
                    }
                }
            }
        } picker: {
            LinkPicker(title: "Выберите локацию", options: available.map(LinkOption.init)) { id in
                item.locationIDs.append(id)
                isPickingPlace = false
            }
        }
    }
}

// MARK: - Закон, сила, идея

private struct LawCard: View {
    @Bindable var item: MetaphysicsConcept
    var project: WritingProject
    var onOpen: (WorldPage) -> Void

    var body: some View {
        ProfilePage {
            WorldEntryHeader(icon: WorldSection.laws.icon, name: $item.name, subtitle: WorldSection.laws.itemTitle)
            ProfileTextSection(title: "Описание", text: $item.details,
                               placeholder: "Что это за закон и как он проявляется...")
            ProfileTextSection(title: "Последствия", text: $item.implications,
                               placeholder: "Что меняет в мире и в жизни героев...")
        }
        .profileMenu(deleteTitle: "Удалить запись", deleteQuestion: "Удалить запись?") {
            WorldTrash.delete(item, name: item.name, lines: [
                ("Описание", item.details), ("Последствия", item.implications)
            ], project: project) { onOpen(.overview) }
        }
    }
}

private struct ResourceCard: View {
    @Bindable var item: WorldResource
    var project: WritingProject
    var onOpen: (WorldPage) -> Void

    var body: some View {
        ProfilePage {
            WorldEntryHeader(icon: WorldSection.resources.icon, name: $item.name, subtitle: WorldSection.resources.itemTitle)
            ProfileTextSection(title: "Как работает", text: $item.details,
                               placeholder: "Откуда берётся и что даёт...")
            ProfileTextSection(title: "Правила", text: $item.rules,
                               placeholder: "Кто и как может использовать...")
            ProfileTextSection(title: "Ограничения", text: $item.limitations,
                               placeholder: "Чего нельзя и чем придётся платить...")
        }
        .profileMenu(deleteTitle: "Удалить запись", deleteQuestion: "Удалить запись?") {
            WorldTrash.delete(item, name: item.name, lines: [
                ("Как работает", item.details), ("Правила", item.rules), ("Ограничения", item.limitations)
            ], project: project) { onOpen(.overview) }
        }
    }
}

private struct IdeaCard: View {
    @Bindable var item: WorldConcept
    var project: WritingProject
    var onOpen: (WorldPage) -> Void

    var body: some View {
        ProfilePage {
            WorldEntryHeader(icon: WorldSection.ideas.icon, name: $item.name,
                             detail: $item.category, detailPlaceholder: "Категория (обычай, религия, философия...)")
            ProfileTextSection(title: "Описание", text: $item.details,
                               placeholder: "Во что верят и почему это важно...")
        }
        .profileMenu(deleteTitle: "Удалить запись", deleteQuestion: "Удалить запись?") {
            WorldTrash.delete(item, name: item.name, lines: [
                ("Категория", item.category), ("Описание", item.details)
            ], project: project) { onOpen(.overview) }
        }
    }
}

// MARK: - Общие части карточек мира

private struct WorldEntryHeader: View {
    let icon: String
    @Binding var name: String
    /// Редактируемая подпись (тип, категория)…
    var detail: Binding<String>? = nil
    var detailPlaceholder: LocalizedStringKey = ""
    /// …или постоянная.
    var subtitle: LocalizedStringKey? = nil

    var body: some View {
        HStack(spacing: Theme.Spacing.l - Theme.Spacing.xxs) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.Palette.accent)
                .frame(width: 72, height: 72)
                .background(Theme.Palette.accent.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                TextField("Название", text: $name)
                    .font(.custom("Georgia", size: 28))
                    .foregroundStyle(Theme.Palette.textPrimary)
                Group {
                    if let detail {
                        TextField(detailPlaceholder, text: detail)
                    } else if let subtitle {
                        Text(subtitle)
                    }
                }
                .font(.body)
                .foregroundStyle(Theme.Palette.textSecondary)
            }
            .textFieldStyle(.plain)
        }
        .padding(.bottom, Theme.Spacing.xxs)
    }
}

/// «Входит в» и «Внутри» — для локаций и организаций.
struct NestingSections: View {
    let id: UUID
    let entries: [WorldEntry]
    let pickTitle: LocalizedStringKey
    let onOpen: (WorldPage) -> Void
    /// (кто, куда); nil — вынуть наружу.
    let move: (UUID, UUID?) -> Void

    @State private var isPickingParent = false
    @State private var isPickingChild = false

    var body: some View {
        let sorted = entries.sortedByName
        let parentID = sorted.first { $0.id == id }?.parentID
        let parent = sorted.first { $0.id == parentID }
        let children = sorted.filter { $0.parentID == id && $0.id != id }

        // Вложить запись в то, что уже лежит внутри неё, нельзя: получится замкнутый круг
        let below = WorldTree.descendants(of: id, in: entries, parent: \.parentID)
        let above = WorldTree.ancestors(of: id, in: entries, parent: \.parentID)
        let parents = sorted.filter { $0.id != id && !below.contains($0.id) }
        let candidates = sorted.filter { $0.id != id && $0.parentID != id && !above.contains($0.id) }

        ProfileLinksSection(title: "Входит в", addHelp: pickTitle,
                            canAdd: parent == nil && !parents.isEmpty, isPicking: $isPickingParent,
                            emptyText: parent == nil ? "Не выбрано" : nil) {
            if let parent {
                LinkChip(title: parent.name, hint: parent.detail, onOpen: { onOpen(parent.page) }) {
                    move(id, nil)
                }
            }
        } picker: {
            LinkPicker(title: pickTitle, options: parents.map(LinkOption.init)) { picked in
                move(id, picked)
                isPickingParent = false
            }
        }

        ProfileLinksSection(title: "Внутри", addHelp: pickTitle,
                            canAdd: !candidates.isEmpty, isPicking: $isPickingChild,
                            emptyText: children.isEmpty ? "Ничего не добавлено" : nil) {
            FlowLayout {
                ForEach(children) { child in
                    LinkChip(title: child.name, hint: child.detail, onOpen: { onOpen(child.page) }) {
                        move(child.id, nil)
                    }
                }
            }
        } picker: {
            LinkPicker(title: pickTitle, options: candidates.map(LinkOption.init)) { picked in
                move(picked, id)
                isPickingChild = false
            }
        }
    }
}

/// Организации, связанные с персонажем или локацией.
struct OrganizationLinksSection: View {
    let world: WorldBuilding?
    let ids: ReferenceWritableKeyPath<WorldStructure, [UUID]>
    let id: UUID
    let onOpen: (WorldPage) -> Void

    @Environment(\.modelContext) fileprivate var modelContext
    @State fileprivate var isPicking = false
    @State private var isCreating = false

    var body: some View {
        let all = (world?.structures ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let linked = all.filter { $0[keyPath: ids].contains(id) }
        let available = all.filter { !$0[keyPath: ids].contains(id) }

        ProfileLinksSection(title: "Организации", addHelp: "Выберите организацию",
                            canAdd: world != nil, isPicking: $isPicking,
                            emptyText: linked.isEmpty ? "Организаций не добавлено" : nil) {
            FlowLayout {
                ForEach(linked, id: \.id) { item in
                    LinkChip(title: item.name, hint: item.type, onOpen: { onOpen(.organization(item)) }) {
                        item[keyPath: ids].removeAll { $0 == id }
                    }
                }
            }
        } picker: {
            // Выбирать не из чего — сразу форма новой организации
            if isCreating || available.isEmpty {
                NewItemForm(title: "Организация", placeholder: "Название",
                            onCancel: { isPicking = false }, onCreate: create)
            } else {
                LinkPicker(title: "Выберите организацию",
                           options: available.map(WorldEntry.init).map(LinkOption.init),
                           onCreateNew: { isCreating = true }) { picked in
                    all.first { $0.id == picked }?[keyPath: ids].append(id)
                    isPicking = false
                }
            }
        }
        .onChange(of: isPicking) { _, isOpen in
            if isOpen { isCreating = false }
        }
    }
}

private extension OrganizationLinksSection {
    /// Создаёт организацию и сразу связывает; открытая карточка не меняется.
    func create(_ name: String) {
        isPicking = false
        guard let world,
              case .organization(let item) = WorldSection.organizations.create(name, in: world, context: modelContext)
        else { return }
        item[keyPath: ids].append(id)
        try? modelContext.save()
    }
}

extension LinkOption {
    init(_ entry: WorldEntry) {
        self.init(id: entry.id, title: entry.name, detail: entry.detail)
    }
}

// MARK: - Корзина

enum WorldTrash {
    /// Кладёт текст записи в корзину и удаляет её. `close` — до удаления, чтобы карточка
    /// не осталась открытой на удалённой записи.
    @MainActor
    static func delete<Model: PersistentModel>(_ item: Model, name: String, type: TrashItemType = .worldEntry,
                                               children: [UUID] = [],
                                               lines: [(title: String, text: String)],
                                               project: WritingProject, close: () -> Void) {
        guard let context = item.modelContext else { return }
        let text = lines.filter { !$0.text.isEmpty }.map { "— \($0.title) —\n\($0.text)" }
        Trash.put(type, title: name.isEmpty ? "Без названия" : name,
                  text: (["Название: \(name)"] + text).joined(separator: "\n\n"),
                  payload: TrashPayload(world: item, children: children), project: project, in: context)
        close()
        context.delete(item)
        try? context.save()
    }
}

// MARK: - Картинки с диска

enum ImageFile {
    @MainActor
    static func open(_ onSelect: @escaping (Data) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png, .heic, .tiff, .bmp, .gif, .webP]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
            onSelect(data)
        }
    }

    /// Уменьшает картинку, если длинная сторона больше `maxSide`. Иначе возвращает как есть.
    static func downscaled(_ data: Data, maxSide: Int) -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              max(width, height) > maxSide,
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxSide
              ] as CFDictionary)
        else { return data }

        let result = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil) else { return data }
        CGImageDestinationAddImage(output, small, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(output) ? result as Data : data
    }
}
