import SwiftUI
import SwiftData

// MARK: - Новый проект

struct NewProjectSheet: View {
    /// Вызывается после закрытия окна: открыть созданный проект.
    let onCreated: (WritingProject) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var type: ProjectType = .book
    @State private var hasError = false
    @FocusState private var isTitleFocused: Bool

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Новый проект") { dismiss() }

            VStack(spacing: Theme.Spacing.l) {
                ProjectTitleField(title: $title, focus: $isTitleFocused)

                HStack(spacing: Theme.Spacing.s) {
                    ForEach([ProjectType.book, .screenplay, .visualNovel], id: \.self) { item in
                        ProjectTypeCard(type: item, isSelected: type == item) { type = item }
                    }
                }

                if hasError {
                    Label("Не удалось создать проект.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                SheetMainButton(title: "Начать работу", action: create)
                    .disabled(trimmedTitle.isEmpty)
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.l)
        }
        .frame(width: 600)
        .background(Theme.Palette.background.ignoresSafeArea())
        .onAppear { isTitleFocused = true }
    }

    private func create() {
        let project = WritingProject(title: trimmedTitle, type: type)
        modelContext.insert(project)
        do {
            try modelContext.save()
            dismiss()
            onCreated(project)
        } catch {
            modelContext.delete(project)
            hasError = true
        }
    }
}

// MARK: - Карточка типа

private struct ProjectTypeCard: View {
    let type: ProjectType
    let isSelected: Bool
    let select: () -> Void

    @State private var isHovered = false

    private var tint: Color { isSelected ? Theme.Palette.accent : Theme.Palette.textSecondary }
    private var border: Color {
        isSelected ? Theme.Palette.accent.opacity(0.6)
                   : isHovered ? Theme.Palette.accent.opacity(0.3) : Theme.Palette.border
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
        Button(action: select) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Image(systemName: type.icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 42, height: 42)
                    .background(tint.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: Theme.Radius.medium + 2, style: .continuous))
                    .padding(.bottom, Theme.Spacing.xs)
                Text(type.name)
                    .font(.system(.body, design: .serif, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                Text(type.summary)
                    .font(.callout)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity, minHeight: 136, alignment: .topLeading)
            .background(shape.fill(isSelected ? Theme.Palette.accent.opacity(0.08) : Theme.Palette.surface))
            .overlay(shape.strokeBorder(border, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(PressButtonStyle(scale: 0.98))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovered = hovering }
        }
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension ProjectType {
    /// Название на экране. rawValue лежит в базе, менять его нельзя.
    var name: LocalizedStringKey {
        switch self {
        case .book:        return "Книга"
        case .screenplay:  return "Сценарий"
        case .visualNovel: return "Визуальная новелла"
        }
    }

    fileprivate var summary: LocalizedStringKey {
        switch self {
        case .book:        return "Главы, персонажи, мир и таймлайны"
        case .screenplay:  return "Сцены, роли и варианты текста"
        case .visualNovel: return "Пока в разработке"
        }
    }
}
