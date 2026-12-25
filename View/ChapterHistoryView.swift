import SwiftUI
import SwiftData
import AppKit

// MARK: - История глав
//
// Слева главы и их версии, справа чем версия отличается от нынешнего текста. Версии сохраняет
// редактор главы раз в полчаса работы.

struct ChapterHistoryView: View {

    private struct Entry: Identifiable {
        let id: UUID
        let title: String
        let project: String
        var count: Int
    }

    private struct Version: Identifiable {
        let id: UUID
        let date: Date
        let content: String
        let isFormatted: Bool
        var words = 0
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale

    @State private var entries: [Entry]? = nil
    @State private var chapterID: UUID? = nil
    @State private var versions: [Version] = []
    @State private var versionID: UUID? = nil
    /// nil — главы уже нет, сравнивать не с чем.
    @State private var chapter: Chapter? = nil
    @State private var comparison: TextComparison? = nil
    @State private var showsWhole = false
    @State private var wasRestored = false

    private var version: Version? { versions.first { $0.id == versionID } }

    var body: some View {
        Group {
            if let entries {
                if entries.isEmpty {
                    EmptyStateView(icon: "clock.arrow.circlepath", title: "Версий пока нет",
                                   hint: "Они сохраняются сами, раз в полчаса работы над главой")
                } else {
                    HStack(spacing: 0) {
                        list(entries).frame(width: 210)
                        Rectangle().fill(Theme.Palette.border).frame(width: 1)
                        detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            loadEntries()
            if chapterID == nil { chapterID = entries?.first?.id }
        }
        .task(id: chapterID) { await loadVersions() }
        .task(id: versionID) { await compare() }
    }

    // MARK: Данные

    private func loadEntries() {
        // Только id, название и дата: каждый снимок хранит полный текст главы
        var descriptor = FetchDescriptor<ChapterSnapshot>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.propertiesToFetch = [\.chapterID, \.chapterTitle, \.createdAt]
        var chapters = FetchDescriptor<Chapter>()
        chapters.propertiesToFetch = [\.id, \.title]
        let current = Dictionary(((try? modelContext.fetch(chapters)) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        var order: [UUID] = []
        var found: [UUID: Entry] = [:]
        for snapshot in (try? modelContext.fetch(descriptor)) ?? [] {
            if found[snapshot.chapterID] != nil {
                found[snapshot.chapterID]?.count += 1
            } else {
                let chapter = current[snapshot.chapterID]
                order.append(snapshot.chapterID)
                found[snapshot.chapterID] = Entry(id: snapshot.chapterID, title: chapter?.title ?? snapshot.chapterTitle,
                                                  project: chapter?.project?.title ?? "", count: 1)
            }
        }
        entries = order.compactMap { found[$0] }
    }

    private func loadVersions() async {
        guard let id = chapterID else { return }
        let snapshots = (try? modelContext.fetch(FetchDescriptor<ChapterSnapshot>(
            predicate: #Predicate { $0.chapterID == id },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        ))) ?? []
        chapter = try? modelContext.fetch(FetchDescriptor<Chapter>(predicate: #Predicate { $0.id == id })).first
        var loaded = snapshots.map {
            Version(id: $0.id, date: $0.createdAt, content: $0.content, isFormatted: $0.formattedData != nil)
        }
        let texts = loaded.map(\.content)
        let words = await Task.detached { texts.map { $0.split(whereSeparator: \.isWhitespace).count } }.value
        guard !Task.isCancelled else { return }
        for i in loaded.indices { loaded[i].words = words[i] }
        versions = loaded
        if !loaded.contains(where: { $0.id == versionID }) { versionID = loaded.first?.id }
    }

    private func compare() async {
        guard let version, let now = chapter?.text else { comparison = nil; return }
        let then = version.content
        let result = await Task.detached(priority: .userInitiated) { TextComparison(then, now) }.value
        guard !Task.isCancelled else { return }
        comparison = result
    }

    private func restore(_ version: Version) {
        let id = version.id
        guard let chapter,
              let snapshot = try? modelContext.fetch(FetchDescriptor<ChapterSnapshot>(predicate: #Predicate { $0.id == id })).first
        else { return }

        // Нынешний текст остаётся в истории, даже если последняя версия была давно
        if !chapter.text.isEmpty, versions.first?.content != chapter.text || versions.first?.isFormatted != true {
            let copy = ChapterSnapshot(chapterID: chapter.id, chapterTitle: chapter.title, content: chapter.text)
            copy.textData = chapter.textData
            modelContext.insert(copy)
        }
        chapter.textData = snapshot.textData ?? Data()
        chapter.text = snapshot.content
        chapter.updatedAt = Date()
        try? modelContext.save()
        EditorReloads.shared.reload(chapter.id)

        wasRestored = true
        loadEntries()
        Task {
            await loadVersions()
            await compare()
        }
    }

    // MARK: Список

    private func list(_ entries: [Entry]) -> some View {
        let hasProjects = Set(entries.map(\.project)).count > 1
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in
                    let isOpen = entry.id == chapterID
                    Button {
                        guard !isOpen else { return }
                        wasRestored = false
                        versions = []
                        versionID = nil
                        comparison = nil
                        chapterID = entry.id
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            (entry.title.isEmpty ? Text("Без названия") : Text(verbatim: entry.title))
                                .font(.body)
                                .foregroundStyle(isOpen ? Theme.Palette.accent : Theme.Palette.textPrimary)
                                .lineLimit(1)
                            HStack(spacing: 4) {
                                Text("\(entry.count) версий")
                                if hasProjects, !entry.project.isEmpty { Text(verbatim: "· \(entry.project)").lineLimit(1) }
                            }
                            .font(.caption)
                            .foregroundStyle(Theme.Palette.textSecondary)
                        }
                        .listRowSelection(false)
                    }
                    .buttonStyle(.plain)

                    if isOpen {
                        ForEach(versions) { version in
                            Button {
                                wasRestored = false
                                versionID = version.id
                            } label: {
                                HStack {
                                    Text(verbatim: dateText(version.date))
                                        .foregroundStyle(version.id == versionID ? Theme.Palette.accent : Theme.Palette.textPrimary)
                                    Spacer(minLength: 4)
                                    Text("\(version.words) сл.")
                                        .foregroundStyle(Theme.Palette.textSecondary)
                                }
                                .font(.callout.monospacedDigit())
                                .lineLimit(1)
                                .listRowSelection(version.id == versionID)
                            }
                            .buttonStyle(.plain)
                            .padding(.leading, Theme.Spacing.xs)
                        }
                    }
                }
            }
            .padding(.vertical, Theme.Spacing.xs)
        }
    }

    private func dateText(_ date: Date) -> String {
        let style = Date.FormatStyle(locale: locale).day().month(.abbreviated).hour().minute()
        let isThisYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        return date.formatted(isThisYear ? style : style.year())
    }

    // MARK: Версия

    /// Показать отличия нельзя: главы нет, текст пуст или совсем другой.
    private var onlyWhole: Bool {
        guard chapter != nil else { return true }
        switch comparison?.verdict {
        case .edits, nil: return false
        default:          return true
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let version {
            VStack(spacing: 0) {
                HStack(spacing: Theme.Spacing.s) {
                    if onlyWhole {
                        message
                            .font(.callout)
                            .foregroundStyle(Theme.Palette.textSecondary)
                    } else {
                        ModeSwitch(first: "Отличия", second: "Вся версия", isSecond: $showsWhole)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.Spacing.m)
                .frame(height: 48)

                Rectangle().fill(Theme.Palette.border).frame(height: 1)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        if showsWhole || onlyWhole {
                            ForEach(Array(version.content.split(whereSeparator: \.isNewline).enumerated()), id: \.offset) { _, line in
                                ComparisonParagraph(pieces: [.init(text: String(line), mark: .same)])
                            }
                        } else if let comparison {
                            changes(comparison)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Spacing.m)
                }
                .id(version.id)
                .background(Theme.Palette.editor)

                Rectangle().fill(Theme.Palette.border).frame(height: 1)
                footer(version)
            }
        }
    }

    private var message: Text {
        if chapter == nil { return Text("Глава удалена. Вернуть её можно из корзины") }
        switch comparison?.verdict {
        case .equal: return wasRestored ? Text("Версия возвращена, прежний текст остался в истории")
                                        : Text("Совпадает с нынешним текстом главы")
        case .emptyRight, .empty: return Text("Сейчас в главе нет текста")
        default:     return Text("Сейчас в главе совсем другой текст")
        }
    }

    /// Изменённые абзацы и по одному соседнему, чтобы было понятно место.
    private func changes(_ comparison: TextComparison) -> some View {
        let rows = comparison.rows
        let shown = rows.indices.filter { i in
            (max(i - 1, 0) ... min(i + 1, rows.count - 1)).contains { rows[$0].edit != nil }
        }
        return ForEach(Array(shown.enumerated()), id: \.element) { n, i in
            let skipped = i - (n == 0 ? 0 : shown[n - 1] + 1)
            if skipped > 0 { gap(skipped) }
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                ForEach(Array(rows[i].merged.enumerated()), id: \.offset) { _, pieces in
                    ComparisonParagraph(pieces: pieces, strikesRemoved: true, isQuiet: rows[i].edit == nil)
                }
            }
            if n == shown.count - 1, rows.count - 1 - i > 0 { gap(rows.count - 1 - i) }
        }
    }

    private func gap(_ count: Int) -> some View {
        Text("\(count) абзацев без изменений")
            .font(.caption)
            .foregroundStyle(Theme.Palette.textSecondary)
            .padding(.vertical, Theme.Spacing.xxs)
    }

    private func footer(_ version: Version) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            if !onlyWhole, !showsWhole {
                Text("Голубым — было в этой версии, золотым — сейчас")
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Button("Скопировать") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(version.content, forType: .string)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.Palette.textSecondary)

            if chapter != nil, comparison != nil, comparison?.verdict != .equal {
                Button { restore(version) } label: {
                    Text("Вернуть эту версию")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Theme.Palette.accent)
                        .padding(.horizontal, Theme.Spacing.s + 2)
                        .frame(height: 30)
                }
                .buttonStyle(GlassCapsuleButtonStyle())
                .help(version.isFormatted ? "Нынешний текст останется в истории"
                      : "Нынешний текст останется в истории. В этой версии сохранён только текст, без курсива и заголовков")
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .frame(height: 50)
    }
}
