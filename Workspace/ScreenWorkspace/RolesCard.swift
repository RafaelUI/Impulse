import SwiftUI
import SwiftData
import PhotosUI

// MARK: - Role List

struct RoleListView: View {
    var project: WritingProject
    @Binding var selectedRole: ScreenRole?
    @Environment(\.modelContext) private var modelContext

    @State private var isAddingRole = false
    @State private var newRoleName = ""

    /// Связь в SwiftData не хранит порядок, без сортировки список мог перемешаться.
    private var sorted: [ScreenRole] {
        (project.screenRoles ?? []).sorted { $0.createdAt < $1.createdAt }
    }

    var body: some View {
        VStack(spacing: 0) {
            ListHeader(title: "Роли") {
                ListHeaderButton(icon: "plus", foreground: Theme.Palette.accent, help: "Новая роль") {
                    isAddingRole = true
                }
                .popover(isPresented: $isAddingRole, arrowEdge: .bottom) {
                    newRoleForm
                }
            }

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(sorted, id: \.persistentModelID) { role in
                        let isSelected = selectedRole?.persistentModelID == role.persistentModelID
                        Button { selectedRole = role } label: {
                            PersonRow(name: role.name, role: role.role,
                                      photoData: role.photoData, isSelected: isSelected)
                                .listRowSelection(isSelected)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, Theme.Spacing.xs)
            }
            .overlay {
                if (project.screenRoles ?? []).isEmpty {
                    EmptyStateView(icon: "person.2.slash", title: "Ролей пока нет", hint: "Нажмите «+» чтобы добавить первую")
                }
            }
        }
        .background(Theme.Palette.background)
    }

    private var newRoleForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Новая роль")
                .font(.headline)
                .foregroundStyle(Color("PrimaryText"))
            TextField("Имя персонажа", text: $newRoleName)
                .textFieldStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(width: 220)
                .glassEffect(in: .rect(cornerRadius: 8))
                .onSubmit {
                    if !newRoleName.trimmingCharacters(in: .whitespaces).isEmpty {
                        addRole(); isAddingRole = false
                    }
                }
            HStack {
                Button("Отмена") { newRoleName = ""; isAddingRole = false }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color("SecondaryText"))
                Spacer()
                Button("Создать") { addRole(); isAddingRole = false }
                    .buttonStyle(.borderedProminent)
                    .disabled(newRoleName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
    }

    private func addRole() {
        let name = newRoleName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let role = ScreenRole(name: name)
        role.project = project
        project.screenRoles = (project.screenRoles ?? []) + [role]
        try? modelContext.save()
        selectedRole = role
        newRoleName = ""
    }
}

// MARK: - Role Card

struct RoleCardView: View {
    @Bindable var role: ScreenRole
    var onSceneTap: (ScreenScene) -> Void = { _ in }
    var onOpenEvent: (UUID) -> Void = { _ in }
    /// Вызывается до удаления, чтобы карточка не осталась открытой на удалённой роли.
    var onDelete: () -> Void = { }
    @Environment(\.modelContext) private var modelContext

    @State private var showDeleteAlert = false
    @State private var photoItem: PhotosPickerItem? = nil

    var body: some View {
        ProfilePage {
            header

            ProfileTextSection(title: "Роль в сюжете", text: $role.plotRole,
                               placeholder: "Какую функцию выполняет в истории...")
            ProfileTextSection(title: "Внешность", text: $role.appearance,
                               placeholder: "Опишите внешность персонажа...")
            ProfileTextSection(title: "Биография", text: $role.biography,
                               placeholder: "История жизни, ключевые события...")
            ProfileTextSection(title: "Способности", text: $role.abilities,
                               placeholder: "Навыки, таланты...")

            Rectangle().fill(Theme.Palette.border).frame(height: 1)

            SceneAppearancesSection(role: role, onSceneTap: onSceneTap)
            RoleTimelineEventsSection(role: role, onOpen: onOpenEvent)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(title: { Text("Выбрать из Фото") }, icon: { Image(systemName: "photo.on.rectangle") })
                    }

                    Button {
                        openRoleImageFromFinder { data in role.photoData = data }
                    } label: {
                        Label(title: { Text("Выбрать файл...") }, icon: { Image(systemName: "folder") })
                    }

                    if role.photoData != nil {
                        Button(role: .destructive) {
                            role.photoData = nil
                        } label: {
                            Label(title: { Text("Удалить фото") }, icon: { Image(systemName: "photo.badge.minus") })
                        }
                    }

                    Divider()

                    Button(role: .destructive) {
                        showDeleteAlert = true
                    } label: {
                        Label(title: { Text("Удалить роль") }, icon: { Image(systemName: "trash") })
                    }
                } label: {
                    GlassToolbarIcon("ellipsis")
                }
                .menuStyle(.button)
                .buttonStyle(PressButtonStyle())
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Ещё")
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .alert("Удалить роль?", isPresented: $showDeleteAlert) {
            Button("Удалить", role: .destructive) { deleteRole() }
            Button("Отмена", role: .cancel) { }
        } message: {
            Text("Это действие нельзя отменить.")
        }
        .onChange(of: photoItem) { _, newItem in
            Task {
                if let data = try? await newItem?.loadTransferable(type: Data.self) {
                    role.photoData = data
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.l - Theme.Spacing.xxs) {
            ProfilePhoto(photoData: role.photoData, name: role.name, selection: $photoItem)

            VStack(alignment: .leading, spacing: 6) {
                TextField("Имя персонажа", text: $role.name)
                    .font(.custom("Georgia", size: 28))
                    .foregroundStyle(Theme.Palette.textPrimary)

                TextField("Роль (главный герой, злодей...)", text: $role.role)
                    .font(.body)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            .textFieldStyle(.plain)
        }
        .padding(.bottom, Theme.Spacing.xxs)
    }

    private func deleteRole() {
        onDelete()
        Trash.put(.role, title: role.name.isEmpty ? "Без имени" : role.name,
                  text: roleSnapshot(role), payload: TrashPayload(role),
                  project: role.project, in: modelContext)
        modelContext.delete(role)
        try? modelContext.save()
    }
}

private func openRoleImageFromFinder(onSelect: @escaping (Data) -> Void) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.jpeg, .png, .heic, .tiff, .bmp, .gif, .webP]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.begin { response in
        guard response == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url) else { return }
        onSelect(data)
    }
}

// MARK: - Scene Appearances Section

struct SceneAppearancesSection: View {
    @Bindable var role: ScreenRole
    var onSceneTap: (ScreenScene) -> Void = { _ in }
    @State private var showScenePicker = false

    /// Все сцены сценария по порядку — отсюда же берутся номера.
    private var ordered: [ScreenScene] {
        (role.project?.scenes ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }

    var body: some View {
        let ids = Set((role.appearsInScenes ?? []).map(\.id))
        let scenes = ordered
        let linked = scenes.enumerated().filter { ids.contains($0.element.id) }
        let available = scenes.filter { !ids.contains($0.id) }

        ProfileLinksSection(title: "Сцены", addHelp: "Добавить сцену",
                            canAdd: !available.isEmpty, isPicking: $showScenePicker,
                            emptyText: linked.isEmpty ? "Ни одной сцены не добавлено" : nil) {
            FlowLayout {
                ForEach(linked, id: \.element.id) { index, scene in
                    LinkChip(number: index + 1, title: scene.title, onOpen: { onSceneTap(scene) }) {
                        role.appearsInScenes?.removeAll { $0.id == scene.id }
                        scene.roles?.removeAll { $0.id == role.id }
                    }
                }
            }
        } picker: {
            ScenePickerPopover(scenes: available) { scene in
                role.appearsInScenes = (role.appearsInScenes ?? []) + [scene]
                if !(scene.roles ?? []).contains(where: { $0.id == role.id }) {
                    scene.roles = (scene.roles ?? []) + [role]
                }
                showScenePicker = false
            }
        }
    }
}

struct ScenePickerPopover: View {
    var scenes: [ScreenScene]
    var onSelect: (ScreenScene) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Выберите сцену")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)

            Divider()

            if scenes.isEmpty {
                Text("Все сцены уже добавлены")
                    .font(.subheadline)
                    .foregroundStyle(Color("SecondaryText"))
                    .padding(16)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(scenes, id: \.id) { scene in
                            Button {
                                onSelect(scene)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(scene.title.isEmpty ? String(localized: "Без названия") : scene.title)
                                            .font(.body)
                                            .foregroundStyle(Color("PrimaryText"))
                                        Text(LocalizedStringKey(scene.status.rawValue))
                                            .font(.caption)
                                            .foregroundStyle(scene.status.color)
                                    }
                                    Spacer()
                                    Image(systemName: "plus")
                                        .foregroundStyle(Color("AccentColor"))
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .frame(minWidth: 240)
        .background(Color("PrimaryAccent"))
    }
}

// MARK: - Role Timeline Events Section

private struct RoleTimelineEvent {
    let track: TimelineTrack
    let node: TimelineNode
}

struct RoleTimelineEventsSection: View {
    @Bindable var role: ScreenRole
    var onOpen: (UUID) -> Void = { _ in }

    @State private var showEventPicker = false

    /// Все узлы проекта, ещё не привязанные к этой роли (доступны для добавления).
    private var availableEvents: [RoleTimelineEvent] {
        guard let project = role.project else { return [] }
        var result: [RoleTimelineEvent] = []
        for track in (project.timelineTracks ?? []) {
            for node in track.eventNodes where !node.roleIDs.contains(role.id) {
                result.append(RoleTimelineEvent(track: track, node: node))
            }
        }
        return result.sorted { $0.node.x < $1.node.x }
    }

    var body: some View {
        let tracks = LinkedTrack.list(in: role.project) { $0.roleIDs.contains(role.id) }
        let available = availableEvents

        ProfileLinksSection(title: "События", addHelp: "Добавить событие",
                            canAdd: !available.isEmpty, isPicking: $showEventPicker,
                            emptyText: tracks.isEmpty ? "Событий не добавлено" : nil) {
            LinkedTracksView(tracks: tracks, onOpen: onOpen) { track, node in
                removeRole(from: RoleTimelineEvent(track: track, node: node))
            }
        } picker: {
            TimelineEventPickerPopover(events: available) { item in
                addRole(to: item)
                showEventPicker = false
            }
        }
    }

    private func addRole(to item: RoleTimelineEvent) {
        var nodes = item.track.nodes
        guard let idx = nodes.firstIndex(where: { $0.id == item.node.id }) else { return }
        if !nodes[idx].roleIDs.contains(role.id) {
            nodes[idx].roleIDs.append(role.id)
            item.track.nodes = nodes
        }
    }

    private func removeRole(from item: RoleTimelineEvent) {
        var nodes = item.track.nodes
        guard let idx = nodes.firstIndex(where: { $0.id == item.node.id }) else { return }
        nodes[idx].roleIDs.removeAll { $0 == role.id }
        item.track.nodes = nodes
    }
}

private struct TimelineEventPickerPopover: View {
    var events: [RoleTimelineEvent]
    var onSelect: (RoleTimelineEvent) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Выберите событие")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)

            Divider()

            if events.isEmpty {
                Text("Нет доступных событий")
                    .font(.subheadline)
                    .foregroundStyle(Color("SecondaryText"))
                    .padding(16)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(events, id: \.node.id) { item in
                            Button {
                                onSelect(item)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: item.node.eventType == .range
                                          ? "arrow.left.and.right"
                                          : "smallcircle.filled.circle")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Color("AccentColor").opacity(0.7))
                                        .frame(width: 16)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.node.title.isEmpty ? String(localized: "Без названия") : item.node.title)
                                            .font(.body)
                                            .foregroundStyle(Color("PrimaryText"))
                                        Text(item.track.title.isEmpty ? String(localized: "Без трека") : item.track.title)
                                            .font(.caption)
                                            .foregroundStyle(Color("SecondaryText"))
                                    }
                                    Spacer()
                                    Image(systemName: "plus")
                                        .foregroundStyle(Color("AccentColor"))
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .frame(minWidth: 260)
        .background(Color("PrimaryAccent"))
    }
}

// MARK: - Trash Snapshot

private func roleSnapshot(_ role: ScreenRole) -> String {
    var lines: [String] = []
    lines.append("Имя: \(role.name)")
    if !role.role.isEmpty { lines.append("Роль: \(role.role)") }
    if !role.appearance.isEmpty { lines.append("\n— Внешность —\n\(role.appearance)") }
    if !role.biography.isEmpty { lines.append("\n— Биография —\n\(role.biography)") }
    if !role.abilities.isEmpty { lines.append("\n— Способности —\n\(role.abilities)") }
    if !role.plotRole.isEmpty { lines.append("\n— Роль в сюжете —\n\(role.plotRole)") }
    return lines.joined(separator: "\n")
}
