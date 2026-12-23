import SwiftUI
import AppKit

// MARK: - Переход к месту в тексте

/// «Открой главу и покажи этот отрывок». Выполняет RichTextEditor.
struct TextJump: Equatable {
    let id = UUID()
    let chapterID: UUID
    let range: NSRange
    let text: String

    init(chapterID: UUID, range: NSRange, text: String) {
        self.chapterID = chapterID
        self.range = range
        self.text = text
    }

    init(_ passage: BookPassage) {
        self.init(chapterID: passage.chapterID, range: passage.range, text: passage.text)
    }

    /// Где отрывок сейчас: текст могли успеть поправить, тогда ищем его по началу.
    func currentRange(in string: String) -> NSRange? {
        let ns = string as NSString
        let trimmed = text as NSString
        if NSMaxRange(range) <= ns.length {
            let exact = ns.range(of: text, options: [], range: range)
            if exact.location != NSNotFound { return exact }
        }
        let start = trimmed.substring(to: min(60, trimmed.length))
        let found = ns.range(of: start)
        guard found.location != NSNotFound else { return nil }
        return NSRange(location: found.location, length: min(trimmed.length, ns.length - found.location))
    }
}

// MARK: - Похожие места

struct SimilarPlacesView: View {
    let project: WritingProject
    let onOpen: (BookPassage) -> Void

    @ObservedObject private var service = EmbeddingService.shared
    @State private var pairs: [SimilarPair]? = nil
    @State private var progress = 0.0

    var body: some View {
        Group {
            if let pairs {
                if pairs.isEmpty {
                    EmptyStateView(icon: "square.on.square", title: "Похожих мест не нашлось",
                                   hint: "Сцены книги не повторяют друг друга")
                } else {
                    list(pairs)
                }
            } else {
                VStack(spacing: Theme.Spacing.s) {
                    ProgressView(value: progress)
                        .frame(width: 220)
                        .tint(Theme.Palette.accent)
                    Text("Читаю книгу...")
                        .font(.callout)
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.Palette.background)
        // Перезапускается, когда модель загрузится; отменяется при уходе из раздела
        .task(id: service.isReady) {
            guard service.isReady, pairs == nil else { return }
            let found = await service.similarPlaces(in: project) { done, total in
                progress = total > 0 ? Double(done) / Double(total) : 0
            }
            guard !Task.isCancelled else { return }
            pairs = found
        }
    }

    private func list(_ pairs: [SimilarPair]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Text("Отрывки, близкие по смыслу: повтор сцены, мотив или параллель. Нажмите, чтобы открыть место в тексте.")
                    .font(.callout)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(pairs) { pair in
                    HStack(alignment: .top, spacing: Theme.Spacing.s) {
                        PassageCard(passage: pair.first, lineLimit: 7) { onOpen(pair.first) }
                        PassageCard(passage: pair.second, lineLimit: 7) { onOpen(pair.second) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 900)
            .padding(Theme.Spacing.l)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Карточка отрывка

struct PassageCard: View {
    let passage: BookPassage
    let lineLimit: Int
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs - 2) {
                Text(passage.chapterTitle.isEmpty ? String(localized: "Без названия") : passage.chapterTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.Palette.accent)
                    .lineLimit(1)
                Text(verbatim: passage.text)
                    .font(.system(.callout, design: .serif))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(lineLimit)
                    .multilineTextAlignment(.leading)
            }
            .padding(Theme.Spacing.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.Palette.surface,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .strokeBorder(isHovered ? Theme.Palette.accent.opacity(0.5) : Theme.Palette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        }
        .buttonStyle(PressButtonStyle(scale: 0.98))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovered = hovering }
        }
    }
}

// MARK: - Панель главы: Связанное

struct PanelRelatedView: View {
    let chapter: Chapter
    /// Позиция курсора в тексте главы.
    let cursor: Int
    let onOpen: (BookPassage) -> Void

    @ObservedObject private var service = EmbeddingService.shared
    @State private var content: RelatedContent? = nil

    private struct Trigger: Equatable {
        let chapterID: UUID
        let place: NSRange?
        let length: Int
        let isReady: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            if let content, !content.isEmpty {
                if !content.passages.isEmpty {
                    header("Похожие отрывки")
                    ForEach(content.passages) { item in
                        PassageCard(passage: item.passage, lineLimit: 5) { onOpen(item.passage) }
                    }
                }
                if !content.characters.isEmpty {
                    header("Персонажи")
                    ForEach(content.characters, id: \.id) { character in
                        CharacterRowView(character: character)
                    }
                }
            } else {
                Text(content == nil ? "Ищу связанные места..." : "К этому абзацу ничего близкого не нашлось.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Пауза перед поиском: пока человек печатает, задача отменяется и начинается заново.
        // Движение курсора внутри того же абзаца ничего не пересчитывает.
        .task(id: Trigger(chapterID: chapter.id,
                          place: EmbeddingService.context(in: chapter.text, around: cursor),
                          length: chapter.text.utf16.count, isReady: service.isReady)) {
            guard service.isReady else { return }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let found = await service.related(toTextAt: cursor, of: chapter)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { content = found }
        }
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.Palette.textSecondary)
            .textCase(.uppercase)
            .tracking(0.8)
    }
}
