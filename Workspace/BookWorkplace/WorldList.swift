import SwiftUI
import SwiftData

// MARK: - Список «Мироустройства»: обзор, дерево локаций, устройство мира

struct WorldListView: View {
    var project: WritingProject
    @Binding var page: WorldPage

    @Environment(\.modelContext) private var modelContext

    @State private var isAddingLocation = false
    @State private var isAddingEntry = false
    @State private var newSection: WorldSection = .organizations
    @State private var collapsed: Set<UUID> = []
    @State private var expanded: Set<WorldSection> = []

    private var world: WorldBuilding? { project.worldBuilding }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Button { page = .overview } label: {
                    HStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "map")
                            .frame(width: 18)
                        Text("Обзор мира")
                        Spacer(minLength: 0)
                    }
                    .font(.body)
                    .foregroundStyle(page == .overview ? Theme.Palette.accent : Theme.Palette.textPrimary)
                    .listRowSelection(page == .overview)
                }
                .buttonStyle(.plain)
                .padding(.top, Theme.Spacing.xs - 1)

                locations
                structure
            }
            .padding(.bottom, Theme.Spacing.xs)
        }
        .background(Theme.Palette.background)
        .onAppear {
            ensureWorldExists()
            reveal(page)
        }
        .onChange(of: page) { _, new in reveal(new) }
    }

    // MARK: Локации

    @ViewBuilder
    private var locations: some View {
        let entries = (world?.locations ?? []).map(WorldEntry.init).sortedByName

        ListHeader(title: "Локации") {
            ListHeaderButton(icon: "plus", foreground: Theme.Palette.accent, help: "Новая локация") {
                isAddingLocation = true
            }
            .popover(isPresented: $isAddingLocation, arrowEdge: .bottom) {
                NewItemForm(title: "Новая локация", placeholder: "Название локации",
                            onCancel: { isAddingLocation = false }) { name in
                    addLocation(name)
                    isAddingLocation = false
                }
            }
        }

        if entries.isEmpty {
            Text("Локаций пока нет")
                .font(.callout)
                .foregroundStyle(Theme.Palette.textSecondary.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, 6)
        } else {
            tree(entries, indent: 0)
        }
    }

    // MARK: Устройство мира

    @ViewBuilder
    private var structure: some View {
        ListHeader(title: "Устройство мира") {
            ListHeaderButton(icon: "plus", foreground: Theme.Palette.accent, help: "Новая запись") {
                isAddingEntry = true
            }
            .popover(isPresented: $isAddingEntry, arrowEdge: .bottom) {
                NewItemForm(title: "Новая запись", placeholder: "Название", section: $newSection,
                            onCancel: { isAddingEntry = false }) { name in
                    addEntry(name)
                    isAddingEntry = false
                }
            }
        }
        .padding(.top, Theme.Spacing.xs)

        ForEach(WorldSection.allCases) { section in
            let entries = section.entries(in: world)
            let isOpen = expanded.contains(section) && !entries.isEmpty

            Button { toggle(section, isEmpty: entries.isEmpty) } label: {
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .opacity(entries.isEmpty ? 0 : 1)
                        .frame(width: WorldTreeRow.chevronWidth)
                    Text(section.title)
                        .foregroundStyle(entries.isEmpty ? Theme.Palette.textSecondary : Theme.Palette.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if !entries.isEmpty {
                        Text(verbatim: "\(entries.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
                .font(.body)
                .listRowSelection(false)
            }
            .buttonStyle(.plain)

            if isOpen {
                tree(entries, indent: 1)
            }
        }
    }

    // MARK: Дерево

    private func tree(_ entries: [WorldEntry], indent: Int) -> some View {
        ForEach(WorldTree.rows(entries, parent: \.parentID, collapsed: collapsed), id: \.item.id) { node in
            WorldTreeRow(
                entry: node.item,
                depth: node.depth + indent,
                hasChildren: node.hasChildren,
                isCollapsed: collapsed.contains(node.item.id),
                isSelected: page == node.item.page,
                onToggle: {
                    withAnimation(.easeOut(duration: 0.15)) {
                        if collapsed.remove(node.item.id) == nil { collapsed.insert(node.item.id) }
                    }
                },
                onSelect: { page = node.item.page }
            )
        }
    }

    /// Пустой раздел раскрывать нечего — сразу предлагаем создать в нём запись.
    private func toggle(_ section: WorldSection, isEmpty: Bool) {
        if isEmpty {
            newSection = section
            isAddingEntry = true
            return
        }
        withAnimation(.easeOut(duration: 0.15)) {
            if expanded.remove(section) == nil { expanded.insert(section) }
        }
    }

    /// Раскрывает всё, что скрывает открытую запись: на неё могли перейти по метке или из поиска.
    private func reveal(_ page: WorldPage) {
        guard let id = page.id else { return }
        let entries: [WorldEntry]
        if let section = page.section {
            expanded.insert(section)
            entries = section.entries(in: world)
        } else {
            entries = (world?.locations ?? []).map(WorldEntry.init)
        }
        collapsed.subtract(WorldTree.ancestors(of: id, in: entries, parent: \.parentID))
    }

    // MARK: Создание

    @discardableResult
    private func ensureWorldExists() -> WorldBuilding {
        if let world = project.worldBuilding { return world }
        let world = WorldBuilding()
        modelContext.insert(world)
        world.project = project
        project.worldBuilding = world
        try? modelContext.save()
        return world
    }

    private func addLocation(_ name: String) {
        let world = ensureWorldExists()
        let location = WorldLocation(name: name)
        modelContext.insert(location)
        world.locations = (world.locations ?? []) + [location]
        try? modelContext.save()
        page = .location(location)
    }

    private func addEntry(_ name: String) {
        page = newSection.create(name, in: ensureWorldExists(), context: modelContext)
    }
}

// MARK: - Строка дерева

struct WorldTreeRow: View {
    static let chevronWidth: CGFloat = 12
    private static let step: CGFloat = 14

    let entry: WorldEntry
    let depth: Int
    let hasChildren: Bool
    let isCollapsed: Bool
    let isSelected: Bool
    let onToggle: () -> Void
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            // Подпись показываем, только если она помещается целиком
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.xs) {
                    name
                    Spacer(minLength: 0)
                    if !entry.detail.isEmpty {
                        Text(verbatim: entry.detail)
                            .font(.caption)
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                }

                name.frame(maxWidth: .infinity, alignment: .leading)
            }
            .lineLimit(1)
            .padding(.leading, Self.chevronWidth + Theme.Spacing.xs + CGFloat(depth) * Self.step)
            .listRowSelection(isSelected)
        }
        .buttonStyle(.plain)
        // Отдельная кнопка поверх строки: раскрытие не должно открывать карточку
        .overlay(alignment: .leading) {
            if hasChildren {
                Button(action: onToggle) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .frame(width: Self.chevronWidth + Theme.Spacing.xs, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, Theme.Spacing.m - Theme.Spacing.xxs + CGFloat(depth) * Self.step)
            }
        }
        .help(Text(verbatim: entry.detail))
    }

    private var name: some View {
        (entry.name.isEmpty ? Text("Без названия") : Text(verbatim: entry.name))
            .font(.body)
            .foregroundStyle(isSelected ? Theme.Palette.accent : Theme.Palette.textPrimary)
    }
}

// MARK: - Форма создания

struct NewItemForm: View {
    let title: LocalizedStringKey
    let placeholder: LocalizedStringKey
    /// Если задан — сначала спрашиваем, что именно создать.
    var section: Binding<WorldSection>? = nil
    let onCancel: () -> Void
    let onCreate: (String) -> Void

    @State private var name = ""

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.Palette.textPrimary)
            if let section {
                Picker("", selection: section) {
                    ForEach(WorldSection.allCases) { Text($0.itemTitle).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.radioGroup)
            }
            TextField(placeholder, text: $name)
                .textFieldStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(width: 220)
                .glassEffect(in: .rect(cornerRadius: 8))
                .onSubmit(create)
            HStack {
                Button("Отмена", action: onCancel)
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.Palette.textSecondary)
                Spacer()
                Button("Создать", action: create)
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmed.isEmpty)
            }
        }
        .padding(18)
    }

    private func create() {
        guard !trimmed.isEmpty else { return }
        onCreate(trimmed)
    }
}
