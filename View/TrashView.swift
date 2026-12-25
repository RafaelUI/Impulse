import SwiftUI
import SwiftData
import AppKit

// MARK: - Корзина в настройках

struct TrashView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TrashItem.deletedAt, order: .reverse) private var items: [TrashItem]
    @Query private var projects: [WritingProject]

    @State private var opened: UUID? = nil
    @State private var restored: (title: String, project: String)? = nil
    @State private var isClearing = false

    var body: some View {
        let known = Set(projects.map(\.id))
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Group {
                    if let restored {
                        Text("«\(restored.title)» снова в проекте «\(restored.project)»")
                            .foregroundStyle(Theme.Palette.accent)
                    } else {
                        Text("Удалённое хранится 2 месяца")
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
                .font(.callout)
                .lineLimit(1)
                Spacer(minLength: Theme.Spacing.s)
                if !items.isEmpty {
                    Button("Очистить всё") { isClearing = true }
                        .buttonStyle(.plain)
                        .font(.callout)
                        .foregroundStyle(.red.opacity(0.8))
                }
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.bottom, Theme.Spacing.s)

            if items.isEmpty {
                EmptyStateView(icon: "trash", title: "Корзина пуста")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            if item.id != items.first?.id {
                                Rectangle().fill(Theme.Palette.border).frame(height: 1)
                                    .padding(.leading, Theme.Spacing.xxl)
                            }
                            TrashRow(item: item,
                                     canRestore: item.payload != nil && item.projectID.map(known.contains) == true,
                                     isOpen: opened == item.id,
                                     onToggle: { opened = opened == item.id ? nil : item.id },
                                     onRestore: { restore(item) },
                                     onDelete: { delete(item) })
                        }
                    }
                    .settingsBox()
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.bottom, Theme.Spacing.l)
                }
            }
        }
        .alert("Очистить корзину?", isPresented: $isClearing) {
            Button("Очистить", role: .destructive) {
                items.forEach(modelContext.delete)
                try? modelContext.save()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Все \(items.count) объектов будут удалены навсегда.")
        }
    }

    private func restore(_ item: TrashItem) {
        let title = item.title
        let project = projects.first { $0.id == item.projectID }?.title ?? item.projectTitle
        guard Trash.restore(item, in: modelContext) else { return }
        withAnimation(.easeOut(duration: 0.2)) { restored = (title, project) }
    }

    private func delete(_ item: TrashItem) {
        modelContext.delete(item)
        try? modelContext.save()
    }
}

private struct TrashRow: View {
    let item: TrashItem
    let canRestore: Bool
    let isOpen: Bool
    let onToggle: () -> Void
    let onRestore: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false
    @State private var isDeleting = false

    private var daysLeft: Int {
        max(Calendar.current.dateComponents([.day], from: Date(), to: item.expiresAt).day ?? 0, 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Spacing.s) {
                Button(action: onToggle) {
                    HStack(spacing: Theme.Spacing.s) {
                        Image(systemName: item.itemType.icon)
                            .font(.body)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.title)
                                .font(.body)
                                .foregroundStyle(Theme.Palette.textPrimary)
                                .lineLimit(1)
                            HStack(spacing: 4) {
                                Text(LocalizedStringKey(item.itemType.rawValue))
                                if !item.projectTitle.isEmpty { Text(verbatim: "· \(item.projectTitle)").lineLimit(1) }
                                Text(verbatim: "·")
                                (daysLeft == 0 ? Text("Скоро удалится") : Text("Ещё \(daysLeft) дн."))
                                    .foregroundStyle(daysLeft < 7 ? AnyShapeStyle(.red.opacity(0.8)) : AnyShapeStyle(Theme.Palette.textSecondary))
                            }
                            .font(.caption)
                            .foregroundStyle(Theme.Palette.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Показать, что внутри")

                if isHovered || isOpen {
                    Button { isDeleting = true } label: {
                        Text("Удалить")
                            .font(.callout)
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                if canRestore {
                    Button(action: onRestore) {
                        Text("Вернуть")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(Theme.Palette.accent)
                            .padding(.horizontal, Theme.Spacing.s)
                            .frame(height: 28)
                    }
                    .buttonStyle(GlassCapsuleButtonStyle())
                }
            }
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, Theme.Spacing.xs + 2)

            if isOpen { content }
        }
        .onHover { isHovered = $0 }
        .alert("Удалить навсегда?", isPresented: $isDeleting) {
            Button("Удалить", role: .destructive, action: onDelete)
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("«\(item.title)» будет удалён без возможности восстановления.")
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ScrollView {
                Text(verbatim: item.snapshot)
                    .font(.system(.callout, design: .serif))
                    .lineSpacing(3)
                    .foregroundStyle(Theme.Palette.textPrimary.opacity(0.85))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                if !canRestore {
                    Text(item.payload == nil ? "Удалено прежней версией приложения: вернуть нельзя, но текст можно скопировать"
                                             : "Проекта больше нет: вернуть нельзя, но текст можно скопировать")
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
                Spacer(minLength: 0)
                Button("Скопировать") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.snapshot, forType: .string)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.Palette.accent)
            }
            .font(.caption)
        }
        .padding(.leading, Theme.Spacing.xxl)
        .padding(.trailing, Theme.Spacing.s)
        .padding(.bottom, Theme.Spacing.s)
    }
}
