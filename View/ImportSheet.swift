import SwiftUI
import SwiftData
import AppKit

// MARK: - Импорт книги
//
// Шаг 1 — рукопись: файл или текст, скопированный из другого редактора, и правила деления
// на главы. Книга от нейросети — на отдельной странице, она нужна немногим.
// Шаг 2 — что получится: название и список глав. До кнопки «Импортировать» в базу ничего не пишется.
// Шаг 3 (только если часть связей не нашлась) — что пропущено.

struct ImportSheet: View {
    /// Вызывается после закрытия окна: открыть созданный проект.
    let onImported: (WritingProject) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var languageManager: LanguageManager

    @State private var isAIPage = false
    @State private var book: ImportedBook? = nil
    @State private var chapters: [ChapterPreview] = []
    @State private var title = ""
    @State private var error: LocalizedStringKey? = nil
    @State private var isPromptCopied = false
    @State private var isDropTarget = false
    @State private var imported: WritingProject? = nil
    @State private var missing: [String] = []
    @FocusState private var isTitleFocused: Bool

    private struct ChapterPreview: Identifiable {
        let id: Int
        let title: String
        let words: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: isAIPage && book == nil ? "Книга от нейросети" : "Импорт книги",
                        back: backAction, close: close)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    if let error { errorBox(error) }
                    if imported != nil {
                        missingLinks
                    } else if let book {
                        summary(book)
                    } else if isAIPage {
                        aiSteps
                    } else {
                        sources
                    }
                }
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.xs)
                .padding(.bottom, Theme.Spacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)

            if let imported {
                footer { SheetMainButton(title: "Открыть") { finish(imported) } }
            } else if book != nil {
                footer {
                    SheetMainButton(title: "Импортировать", action: runImport)
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } else if !isAIPage {
                footer { aiLink }
            }
        }
        .frame(width: 560, height: 640)
        .background(Theme.Palette.background.ignoresSafeArea())
        // Файл можно бросить в любое место окна
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard book == nil, !files.isEmpty else { return false }
            load { try ImportService.read(files: files) }
            return true
        } isTargeted: { isDropTarget = $0 }
    }

    private var backAction: (() -> Void)? {
        guard imported == nil else { return nil }
        if book != nil { return { book = nil; error = nil } }
        if isAIPage { return { isAIPage = false; error = nil } }
        return nil
    }

    /// Книга уже в базе — крестик просто открывает её, а не бросает на полпути.
    private func close() {
        if let imported { finish(imported) } else { dismiss() }
    }

    private func footer(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.Palette.border).frame(height: 1)
            content()
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.vertical, Theme.Spacing.m)
        }
    }

    private func caption(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .textCase(.uppercase)
            .font(.caption.weight(.semibold))
            .tracking(0.8)
            .foregroundStyle(Theme.Palette.textSecondary)
    }

    private func errorBox(_ text: LocalizedStringKey) -> some View {
        Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle") }
            .font(.callout)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .padding(Theme.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
    }

    // MARK: Шаг 1 — рукопись

    private var sources: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            VStack(spacing: Theme.Spacing.s) {
                dropZone
                ImportSourceRow(icon: "doc.on.clipboard", title: "Вставить скопированный текст",
                                hint: "Скопируйте рукопись в Word, Pages, Google Docs или другом редакторе и нажмите сюда",
                                action: pasteText)
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                caption("Как рукопись делится на главы")
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    rule("1.circle", "По строкам «Глава 1», «Глава 2. Маяк», «Пролог», «Эпилог».")
                    rule("2.circle", "Если таких строк нет — по заголовкам: строкам крупнее основного текста или с # в Markdown.")
                    rule("3.circle", "Если нет и заголовков, весь текст станет одной главой.")
                    Rectangle().fill(Theme.Palette.border).frame(height: 1)
                    rule("textformat", "Сохранятся жирный, курсив и подчёркивание, но не картинки и цвет.")
                    rule("eye", "Перед импортом вы увидите список глав. Исходный файл не изменится.")
                }
                .padding(Theme.Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .settingsBox()
            }
        }
    }

    private var dropZone: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
        return Button(action: chooseFiles) {
            VStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(Theme.Palette.accent)
                    .padding(.bottom, Theme.Spacing.xxs)
                Text("Перетащите рукопись сюда или нажмите, чтобы выбрать")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .multilineTextAlignment(.center)
                Text("Word (DOCX, DOC), ODT, RTF, TXT, Markdown. Можно несколько файлов")
                    .font(.callout)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity, minHeight: 136)
            .background(shape.fill(isDropTarget ? Theme.Palette.accent.opacity(0.10) : Theme.Palette.surface))
            .overlay(shape.strokeBorder(isDropTarget ? Theme.Palette.accent : Theme.Palette.accent.opacity(0.35),
                                        style: StrokeStyle(lineWidth: 1, dash: [6, 4])))
            .contentShape(shape)
        }
        .buttonStyle(PressButtonStyle(scale: 0.99))
        .animation(.easeOut(duration: 0.15), value: isDropTarget)
    }

    private func rule(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
            Image(systemName: icon)
                .foregroundStyle(Theme.Palette.accent)
                .frame(width: 18)
            Text(text)
                .foregroundStyle(Theme.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }

    // MARK: Шаг 1 — книга от нейросети

    private var aiLink: some View {
        Button { isAIPage = true; error = nil } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "sparkles")
                Text("Книга от нейросети: главы, персонажи, мир и таймлайны")
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .font(.callout)
            .foregroundStyle(Theme.Palette.textSecondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var aiSteps: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Нейросеть может написать книгу целиком, вместе с персонажами, миром и таймлайнами. Impulse только переносит готовый ответ: сам он ничего ей не отправляет.")
                .font(.callout)
                .foregroundStyle(Theme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, Theme.Spacing.xs)
            ImportSourceRow(icon: isPromptCopied ? "checkmark" : "1.circle",
                            title: isPromptCopied ? "Задание скопировано" : "Скопировать задание для нейросети",
                            hint: "Вставьте его в чат с любой нейросетью и впишите свою идею",
                            action: copyPrompt)
            ImportSourceRow(icon: "2.circle", title: "Вставить ответ",
                            hint: "Скопируйте ответ нейросети целиком",
                            action: pasteText)
            ImportSourceRow(icon: "folder", title: "Выбрать файл с ответом",
                            hint: "Если нейросеть прислала книгу файлом JSON или несколькими частями",
                            action: chooseFiles)
        }
    }

    // MARK: Чтение

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImportService.fileTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        load { try ImportService.read(files: panel.urls) }
    }

    private func pasteText() {
        load { try ImportService.read(pasteboard: .general) }
    }

    private func copyPrompt() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ImportPrompt.text(language: languageManager.currentLanguage),
                                       forType: .string)
        isPromptCopied = true
        error = nil
    }

    private func load(_ read: () throws -> ImportedBook) {
        error = nil
        do {
            let result = try read()
            title = result.title
            chapters = result.chapters.enumerated().map { i, chapter in
                ChapterPreview(id: i, title: chapter.title,
                               words: chapter.text.string.split(whereSeparator: \.isWhitespace).count)
            }
            book = result
            isTitleFocused = title.isEmpty
        } catch let e as ImportError {
            error = message(for: e)
        } catch {
            self.error = "Не удалось прочитать файл."
        }
    }

    private func message(for error: ImportError) -> LocalizedStringKey {
        switch error {
        case .unreadable(let name): return "Не удалось прочитать файл «\(name)»."
        case .unsupported(let name):
            return "Файл «\(name)» не подходит. Сохраните рукопись в DOCX, RTF или TXT: в Pages это «Файл → Экспортировать в»."
        case .truncatedJSON: return "Ответ нейросети обрывается на полуслове. Попросите её продолжить или прислать книгу по частям."
        case .invalidJSON:   return "В тексте есть ошибка формата. Попросите нейросеть прислать исправленный JSON целиком."
        case .empty:         return "Здесь нет текста книги."
        }
    }

    // MARK: Шаг 2

    private func summary(_ book: ImportedBook) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            ProjectTitleField(title: $title, focus: $isTitleFocused)

            let extras = extraCounts(book)
            if !extras.isEmpty {
                FlowLayout(spacing: Theme.Spacing.xs) {
                    ForEach(extras, id: \.icon) { item in
                        HStack(spacing: Theme.Spacing.xs - 2) {
                            Image(systemName: item.icon).foregroundStyle(Theme.Palette.accent)
                            Text(item.name).foregroundStyle(Theme.Palette.textPrimary)
                            Text(item.count, format: .number).foregroundStyle(Theme.Palette.textSecondary)
                        }
                        .font(.callout)
                        .padding(.horizontal, Theme.Spacing.s)
                        .frame(height: 30)
                        .background(Capsule().fill(Theme.Palette.accent.opacity(0.10)))
                    }
                }
            }

            if !chapters.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    HStack {
                        caption("Главы")
                        Spacer()
                        HStack(spacing: Theme.Spacing.xs - 2) {
                            Text("\(chapters.count) глав")
                            Text(verbatim: "·")
                            Text("\(chapters.reduce(0) { $0 + $1.words }) слов")
                        }
                        .font(.callout)
                        .foregroundStyle(Theme.Palette.textSecondary)
                    }
                    if book.isUndivided, chapters.count == 1 {
                        Text("Заголовков не нашлось, поэтому вся рукопись станет одной главой. Чтобы разделить её, добавьте в текст строки «Глава 1», «Глава 2» и импортируйте ещё раз.")
                            .font(.callout)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    chapterList
                }
            }
        }
    }

    private var chapterList: some View {
        LazyVStack(spacing: 0) {
            ForEach(chapters) { chapter in
                if chapter.id > 0 {
                    Rectangle().fill(Theme.Palette.border).frame(height: 1).padding(.leading, Theme.Spacing.xxl)
                }
                HStack(spacing: Theme.Spacing.s) {
                    Text(chapter.id + 1, format: .number)
                        .monospacedDigit()
                        .foregroundStyle(Theme.Palette.accent)
                        .frame(width: 28, alignment: .trailing)
                    Text(verbatim: chapter.title)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: Theme.Spacing.s)
                    Text("\(chapter.words) слов")
                        .monospacedDigit()
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
                .font(.callout)
                .padding(.trailing, Theme.Spacing.m)
                .padding(.leading, Theme.Spacing.xs)
                .frame(height: 36)
            }
        }
        .settingsBox()
    }

    private func extraCounts(_ book: ImportedBook) -> [(icon: String, name: LocalizedStringKey, count: Int)] {
        let all: [(icon: String, name: LocalizedStringKey, count: Int)] = [
            ("person.2", "Персонажи", book.characters.count),
            ("mappin.and.ellipse", "Локации", book.locations.count),
            ("calendar.day.timeline.left", "Треки", book.timelines.count),
            ("smallcircle.filled.circle", "События", book.eventCount),
        ]
        return all.filter { $0.count > 0 }
    }

    private func runImport() {
        guard let book else { return }
        do {
            let result = try ImportService.insert(book, title: title.trimmingCharacters(in: .whitespaces),
                                                  into: modelContext)
            if result.missing.isEmpty {
                finish(result.project)
            } else {
                missing = result.missing
                imported = result.project
            }
        } catch {
            self.error = "Не удалось сохранить книгу."
        }
    }

    private func finish(_ project: WritingProject) {
        dismiss()
        onImported(project)
    }

    // MARK: Шаг 3

    private var missingLinks: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Книга импортирована")
                .font(.headline)
                .foregroundStyle(Theme.Palette.textPrimary)
            Text("Эти имена упоминаются в книге, но их нет среди персонажей и локаций. Связи с ними пропущены:")
                .font(.callout)
                .foregroundStyle(Theme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: missing.joined(separator: "\n"))
                .foregroundStyle(Theme.Palette.textPrimary)
                .textSelection(.enabled)
        }
    }
}

// MARK: - Строка-кнопка

private struct ImportSourceRow: View {
    let icon: String
    let title: LocalizedStringKey
    let hint: LocalizedStringKey
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Theme.Palette.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.Palette.textPrimary)
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.Spacing.m)
            .background(Theme.Palette.surface,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                    .strokeBorder(isHovered ? Theme.Palette.accent.opacity(0.5) : Theme.Palette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        }
        .buttonStyle(PressButtonStyle(scale: 0.98))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovered = hovering }
        }
    }
}

// MARK: - Задание для нейросети

enum ImportPrompt {

    static func text(language: String) -> String {
        language == "ru" ? russian : english.replacingOccurrences(
            of: "{LANGUAGE}", with: language == "de" ? "German" : "English")
    }

    private static let russian = """
    Напиши книгу и верни её одним JSON-объектом: я импортирую его в программу для писателей.

    Идея книги: [впишите жанр, сюжет, настроение — или оставьте выбор нейросети]
    Объём: 10 глав по 500–900 слов, 6–8 персонажей, 6–10 локаций, 3 таймлайна по 5–8 событий.

    Формат (поля называй точно так же, значения пиши по-русски):

    {
      "title": "Название книги",
      "genres": ["жанр"],
      "characters": [
        {
          "name": "Имя Фамилия",
          "role": "Главный герой",
          "age": 30,
          "appearance": "Внешность",
          "biography": "Биография",
          "abilities": "Способности и навыки",
          "plotRole": "Роль в сюжете",
          "locations": ["Название локации"]
        }
      ],
      "world": {
        "locations": [
          {
            "name": "Название локации",
            "type": "город",
            "description": "Одним абзацем: что это за место",
            "atmosphere": "Настроение, запахи, звуки",
            "geography": "Рельеф, климат, особенности",
            "artifacts": "Артефакты этого места",
            "organizations": "Связанные организации",
            "parent": "Локация, внутри которой она находится, или пустая строка"
          }
        ]
      },
      "chapters": [
        {
          "title": "Название главы без слова «Глава» и номера",
          "text": "Полный текст главы. Абзацы разделяй \\n\\n. Можно *курсив*, **жирный** и > цитату.",
          "notes": "Заметка автора к главе",
          "status": "draft",
          "color": "blue",
          "tags": ["mystery"],
          "characters": ["Имя Фамилия"],
          "locations": ["Название локации"]
        }
      ],
      "timelines": [
        {
          "title": "Название линии",
          "events": [
            {
              "title": "Событие",
              "note": "Что произошло",
              "chapter": 1,
              "endChapter": 3,
              "characters": ["Имя Фамилия"],
              "locations": ["Название локации"]
            }
          ]
        }
      ]
    }

    Правила:
    - Имена персонажей и названия локаций везде пиши одинаково, буква в букву: по ним строятся связи.
    - chapter — номер главы, начиная с 1. endChapter указывай, только если событие длится до другой главы. События в таймлайне располагай по порядку.
    - status: draft, in_progress, done или needs_revision.
    - color: red, orange, yellow, green, blue, purple, gray или пустая строка.
    - tags выбирай только из списка: \(tagNames).
    - Кавычки внутри текста — «ёлочки» или \\", чтобы не сломать JSON.
    - Кроме JSON ничего не пиши. Если ответ не помещается целиком, пришли несколько отдельных законченных JSON-объектов того же формата: в первом — всё, кроме глав, в следующих — только title и chapters по порядку.
    """

    private static let english = """
    Write a book and return it as a single JSON object: I will import it into a writing app.

    Book idea: [describe the genre, plot and mood, or leave the choice to the AI]
    Size: 10 chapters of 500–900 words, 6–8 characters, 6–10 locations, 3 timelines with 5–8 events each.

    Format (keep the field names exactly as they are, write the values in {LANGUAGE}):

    {
      "title": "Book title",
      "genres": ["genre"],
      "characters": [
        {
          "name": "Full Name",
          "role": "Protagonist",
          "age": 30,
          "appearance": "Appearance",
          "biography": "Biography",
          "abilities": "Abilities and skills",
          "plotRole": "Role in the plot",
          "locations": ["Location name"]
        }
      ],
      "world": {
        "locations": [
          {
            "name": "Location name",
            "type": "city",
            "description": "One paragraph: what this place is",
            "atmosphere": "Mood, smells, sounds",
            "geography": "Terrain, climate, features",
            "artifacts": "Artifacts of this place",
            "organizations": "Related organizations",
            "parent": "The location it is inside of, or an empty string"
          }
        ]
      },
      "chapters": [
        {
          "title": "Chapter title without the word Chapter or a number",
          "text": "Full chapter text. Separate paragraphs with \\n\\n. You may use *italics*, **bold** and > quotes.",
          "notes": "Author's note for the chapter",
          "status": "draft",
          "color": "blue",
          "tags": ["mystery"],
          "characters": ["Full Name"],
          "locations": ["Location name"]
        }
      ],
      "timelines": [
        {
          "title": "Storyline name",
          "events": [
            {
              "title": "Event",
              "note": "What happened",
              "chapter": 1,
              "endChapter": 3,
              "characters": ["Full Name"],
              "locations": ["Location name"]
            }
          ]
        }
      ]
    }

    Rules:
    - Spell character and location names identically everywhere: links are built from them.
    - chapter is the chapter number starting from 1. Use endChapter only if the event lasts until another chapter. List events in order.
    - status: draft, in_progress, done or needs_revision.
    - color: red, orange, yellow, green, blue, purple, gray or an empty string.
    - tags only from this list: \(tagNames).
    - Escape quotation marks inside text as \\" so the JSON stays valid.
    - Write nothing except the JSON. If it does not fit into one reply, send several separate complete JSON objects of the same format: everything except the chapters in the first one, then only title and chapters, in order.
    """

    private static var tagNames: String {
        allChapterTagKeys.map { $0.replacingOccurrences(of: "tag.", with: "") }.joined(separator: ", ")
    }
}
