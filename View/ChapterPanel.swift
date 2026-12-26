import SwiftUI
import SwiftData

// MARK: - Панель главы
//
// Справа от текста. «О главе» — статус, персонажи, локации, теги и заметки на одной странице;
// «Связанное» — что в книге похоже на абзац под курсором.

struct ChapterPanel: View {
    let chapter: Chapter
    let cursor: Int
    let links: ChapterPanelLinks

    @AppStorage("chapterPanelShowsRelated") private var showsRelated = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                ModeSwitch(first: "О главе", second: "Связанное", isSecond: $showsRelated)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.xxs)

            ScrollView {
                Group {
                    if showsRelated {
                        PanelRelatedView(chapter: chapter, cursor: cursor, links: links)
                    } else {
                        ChapterAbout(chapter: chapter, links: links)
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, Theme.Spacing.s)
            }
        }
        .background(Theme.Palette.background)
    }
}

/// Куда ведут плашки и отрывки панели.
struct ChapterPanelLinks {
    var openPassage: (BookPassage) -> Void = { _ in }
    var openCharacter: (Character) -> Void = { _ in }
    var openLocation: (WorldLocation) -> Void = { _ in }
}

extension Chapter {
    func link(_ character: Character) {
        guard !(characters ?? []).contains(where: { $0.id == character.id }) else { return }
        characters = (characters ?? []) + [character]
        try? modelContext?.save()
    }
}

// MARK: - О главе

private struct ChapterAbout: View {
    @Bindable var chapter: Chapter
    let links: ChapterPanelLinks

    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @State private var isPickingCharacter = false
    @State private var isPickingLocation = false
    @State private var isPickingTag = false
    @State private var volume: (words: Int, characters: Int)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l - 4) {
            StatusSwitch(status: chapter.status) {
                chapter.status = $0
                try? modelContext.save()
            }
            characters
            locations
            tags
            ProfileTextSection(title: "Заметки", text: notes, placeholder: "Добавьте заметки к главе...")
            if let volume {
                HStack(spacing: 4) {
                    Text("\(volume.words) слов")
                    Text(verbatim: "·")
                    Text("\(volume.characters) знаков")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .task(id: [chapter.id.hashValue, chapter.updatedAt.hashValue]) {
            // Первый раз сразу, дальше — когда в наборе пауза
            if volume != nil { try? await Task.sleep(for: .milliseconds(600)) }
            guard !Task.isCancelled else { return }
            let text = chapter.text
            let new = await Task.detached(priority: .utility) {
                (words: text.split(whereSeparator: \.isWhitespace).count, characters: text.filter { !$0.isNewline }.count)
            }.value
            guard !Task.isCancelled else { return }
            volume = new
        }
    }

    private var notes: Binding<String> {
        Binding(get: { chapter.notes }, set: { new in
            guard new != chapter.notes else { return }
            chapter.notes = new
            DeferredSave.schedule(modelContext)
        })
    }

    private var characters: some View {
        let linked = (chapter.characters ?? []).sorted { $0.createdAt < $1.createdAt }
        let ids = Set(linked.map(\.id))
        let available = (chapter.project?.characters ?? [])
            .filter { !ids.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        return ProfileLinksSection(title: "Персонажи", addHelp: "Добавить персонажа", canAdd: !available.isEmpty,
                                   isPicking: $isPickingCharacter,
                                   emptyText: linked.isEmpty ? "Персонажей не добавлено" : nil) {
            FlowLayout {
                ForEach(linked) { character in
                    LinkChip(avatar: Avatar(character), title: character.name, hint: character.role,
                             onOpen: { links.openCharacter(character) }) {
                        chapter.characters?.removeAll { $0.id == character.id }
                        try? modelContext.save()
                    }
                }
            }
        } picker: {
            LinkPicker(title: "Выберите персонажа",
                       options: available.map { LinkOption(id: $0.id, title: $0.name, detail: $0.role) }) { id in
                if let character = available.first(where: { $0.id == id }) { chapter.link(character) }
                isPickingCharacter = false
            }
        }
    }

    private var locations: some View {
        let all = (chapter.project?.worldBuilding?.locations ?? [])
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let ids = Set((chapter.locations ?? []).map(\.id))
        let linked = all.filter { ids.contains($0.id) }
        let available = all.filter { !ids.contains($0.id) }

        return ProfileLinksSection(title: "Локации", addHelp: "Добавить локацию", canAdd: !available.isEmpty,
                                   isPicking: $isPickingLocation,
                                   emptyText: linked.isEmpty ? "Локаций не добавлено" : nil) {
            FlowLayout {
                ForEach(linked) { location in
                    LinkChip(title: location.name, hint: location.type, onOpen: { links.openLocation(location) }) {
                        chapter.locations?.removeAll { $0.id == location.id }
                        try? modelContext.save()
                    }
                }
            }
        } picker: {
            LinkPicker(title: "Выберите локацию",
                       options: available.map { LinkOption(id: $0.id, title: $0.name, detail: $0.type) }) { id in
                if let location = available.first(where: { $0.id == id }) {
                    chapter.locations = (chapter.locations ?? []) + [location]
                    try? modelContext.save()
                }
                isPickingLocation = false
            }
        }
    }

    private var tags: some View {
        ProfileLinksSection(title: "Теги", addHelp: "tag.add", canAdd: true, isPicking: $isPickingTag,
                            emptyText: chapter.tags.isEmpty ? "tag.empty" : nil) {
            FlowLayout {
                ForEach(chapter.tags, id: \.self) { tag in
                    LinkChip(title: AppText.string(tag, locale)) { toggle(tag) }
                }
            }
        } picker: {
            TagPicker(selected: chapter.tags, onToggle: toggle)
        }
    }

    private func toggle(_ tag: String) {
        if chapter.tags.contains(tag) { chapter.tags.removeAll { $0 == tag } } else { chapter.tags.append(tag) }
        try? modelContext.save()
    }
}

// MARK: - Теги

/// Ключи локализации: в главе хранятся они, а не слова.
let allChapterTagKeys: [String] = [
    "tag.intrigue", "tag.conflict", "tag.character_reveal", "tag.backstory", "tag.mystery",
    "tag.tension", "tag.plot_twist", "tag.discovery", "tag.journey", "tag.encounter",
    "tag.parting", "tag.danger", "tag.battle", "tag.investigation", "tag.romance",
    "tag.betrayal", "tag.alliance", "tag.trial", "tag.victory", "tag.defeat",
    "tag.planning", "tag.escape", "tag.chase", "tag.revelation", "tag.inner_conflict",
    "tag.relationship_development", "tag.sacrifice", "tag.hope", "tag.despair", "tag.climax"
]

/// Все теги плашками: можно отметить сразу несколько.
private struct TagPicker: View {
    let selected: [String]
    let onToggle: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("tag.picker.title")
                .font(.headline)
                .foregroundStyle(Theme.Palette.textPrimary)
            FlowLayout(spacing: 6) {
                ForEach(allChapterTagKeys, id: \.self) { key in
                    let isOn = selected.contains(key)
                    Button { onToggle(key) } label: {
                        Text(LocalizedStringKey(key))
                            .font(.callout)
                            .foregroundStyle(isOn ? Theme.Palette.accent : Theme.Palette.textPrimary)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Capsule().fill(isOn ? Theme.Palette.accent.opacity(0.16) : Theme.Palette.textPrimary.opacity(0.06)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
        .padding(Theme.Spacing.m)
        .frame(width: 380)
        .background(Theme.Palette.background)
    }
}

// MARK: - Статус

/// Все статусы на виду, меняются одним нажатием. Общий для главы и сцены.
struct StatusSwitch: View {
    let status: ChapterStatus
    let onSelect: (ChapterStatus) -> Void

    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(ChapterStatus.allCases, id: \.self) { item in
                let isOn = item == status
                Button { onSelect(item) } label: {
                    Text(LocalizedStringKey(item.rawValue))
                        .font(.callout.weight(isOn ? .semibold : .regular))
                        .foregroundStyle(isOn ? Theme.Palette.accent : Theme.Palette.textSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(isOn ? Theme.Palette.accent.opacity(0.14) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        // Подпись первой кнопки — вровень с заголовками ниже
        .padding(.leading, -10)
    }
}

// MARK: - Кружок с фото или первой буквой

struct Avatar: View {
    private let name: String
    private let image: NSImage?

    private static let cache = NSCache<NSString, NSImage>()

    init(_ character: Character) {
        name = character.name
        image = character.photoData.flatMap { Self.thumbnail($0, id: character.id) }
    }

    /// Панель перерисовывается при наборе текста, а фото бывает на несколько мегабайт:
    /// храним уменьшенное.
    private static func thumbnail(_ data: Data, id: UUID) -> NSImage? {
        let key = "\(id.uuidString)-\(data.count)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = NSImage(data: ImageFile.downscaled(data, maxSide: 64)) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Text(verbatim: name.prefix(1).uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.Palette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.Palette.accent.opacity(0.16))
            }
        }
        .frame(width: 18, height: 18)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
