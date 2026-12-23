import SwiftUI
import SwiftData
import AppKit

// MARK: - Импорт книги
//
// Шаг 1 — откуда взять книгу (файлы, буфер обмена) или задание для нейросети.
// Шаг 2 — что нашлось, название и кнопка «Импортировать».
// Шаг 3 (только если часть связей не нашлась) — что пропущено.

struct ImportSheet: View {
    /// Вызывается после закрытия окна: открыть созданный проект.
    let onImported: (WritingProject) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var languageManager: LanguageManager

    @State private var book: ImportedBook? = nil
    @State private var title = ""
    @State private var error: LocalizedStringKey? = nil
    @State private var isPromptCopied = false
    @State private var imported: WritingProject? = nil
    @State private var missing: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().background(Theme.Palette.border)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    if imported != nil {
                        missingLinks
                    } else if let book {
                        summary(book)
                    } else {
                        sources
                    }
                    if let error {
                        Label { Text(error) } icon: { Image(systemName: "exclamationmark.triangle") }
                            .font(.callout)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(Theme.Spacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let imported {
                Divider().background(Theme.Palette.border)
                mainButton("Открыть") { finish(imported) }
            } else if book != nil {
                Divider().background(Theme.Palette.border)
                mainButton("Импортировать", action: runImport)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .frame(width: 440, height: 480)
        .background(Theme.Palette.background.ignoresSafeArea())
    }

    // MARK: Шапка

    private var header: some View {
        HStack {
            Text("Импорт книги")
                .font(.system(.title3, design: .serif, weight: .semibold))
                .foregroundStyle(Theme.Palette.textPrimary)
            Spacer()
            if imported == nil {
                if book != nil {
                    Button("Назад") { book = nil; error = nil }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .padding(.trailing, Theme.Spacing.s)
                }
                Button("Отмена") { dismiss() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.l)
        .padding(.bottom, Theme.Spacing.m + Theme.Spacing.xxs)
    }

    // MARK: Шаг 1

    private var sources: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            ImportSourceRow(icon: "folder", title: "Выбрать файлы",
                            hint: "Книга от нейросети (JSON) или рукопись: DOCX, RTF, TXT, Markdown",
                            action: chooseFiles)
            ImportSourceRow(icon: "doc.on.clipboard", title: "Вставить из буфера обмена",
                            hint: "Скопируйте ответ нейросети целиком",
                            action: pasteText)

            Text("НЕТ ГОТОВОЙ КНИГИ?")
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.Palette.textSecondary)
                .padding(.top, Theme.Spacing.s)

            ImportSourceRow(icon: isPromptCopied ? "checkmark" : "sparkles",
                            title: isPromptCopied ? "Задание скопировано" : "Скопировать задание для нейросети",
                            hint: "Впишите в него идею: нейросеть создаст главы, персонажей, мир и таймлайны",
                            action: copyPrompt)
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImportService.fileTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        load { try ImportService.read(files: panel.urls) }
    }

    private func pasteText() {
        load { try ImportService.read(text: NSPasteboard.general.string(forType: .string) ?? "") }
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
            book = result
        } catch let e as ImportError {
            error = message(for: e)
        } catch {
            self.error = "Не удалось прочитать файл."
        }
    }

    private func message(for error: ImportError) -> LocalizedStringKey {
        switch error {
        case .unreadable(let name): return "Не удалось прочитать файл «\(name)»."
        case .truncatedJSON: return "Ответ нейросети обрывается на полуслове. Попросите её продолжить или прислать книгу по частям."
        case .invalidJSON:   return "В тексте есть ошибка формата. Попросите нейросеть прислать исправленный JSON целиком."
        case .empty:         return "Здесь нет текста книги."
        }
    }

    // MARK: Шаг 2

    private func summary(_ book: ImportedBook) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("НАЗВАНИЕ")
                    .font(.caption.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(Theme.Palette.textSecondary)
                TextField("Название проекта", text: $title)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .padding(Theme.Radius.medium)
                    .background(Theme.Palette.accent.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: Theme.Spacing.xs))
            }

            VStack(spacing: Theme.Spacing.s) {
                countRow("doc.text", "Главы", book.chapters.count)
                countRow("person.2", "Персонажи", book.characters.count)
                countRow("mappin.and.ellipse", "Локации", book.locations.count)
                countRow("calendar.day.timeline.left", "Треки", book.timelines.count)
                countRow("smallcircle.filled.circle", "События", book.eventCount)
            }
        }
    }

    private func countRow(_ icon: String, _ name: LocalizedStringKey, _ count: Int) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: icon)
                .foregroundStyle(Theme.Palette.accent)
                .frame(width: 20)
            Text(name)
                .foregroundStyle(Theme.Palette.textPrimary)
            Spacer()
            Text(count, format: .number)
                .monospacedDigit()
                .foregroundStyle(Theme.Palette.textSecondary)
        }
        .opacity(count == 0 ? 0.45 : 1)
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

    // MARK: Общее

    private func mainButton(_ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.Palette.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(GlassCapsuleButtonStyle(glass: .impulseBackground))
        .keyboardShortcut(.defaultAction)
        .padding(Theme.Spacing.l)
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
