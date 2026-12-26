import SwiftUI
import SwiftData

// MARK: - Панель «О сцене»
//
// Стоит справа от текста сцены: статус, роли, описание, место, хронометраж и заметки на одной
// странице. Открывается кнопкой в тулбаре и по ⌘I.

struct ScenePanel: View {
    @Bindable var scene: ScreenScene
    /// Открытая вариация: по ней считается объём.
    let variation: Int
    let onOpenRole: (ScreenRole) -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var isPickingRole = false
    @State private var volume: Volume? = nil

    private struct Volume: Equatable {
        let words: Int
        let characters: Int
        let variations: Int

        /// Страница сценария идёт около минуты, на ней примерно 180 слов.
        var minutes: Double { Double(words) / 180 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l - 4) {
                statuses
                roles
                ProfileTextSection(title: "Описание", text: saved($scene.sceneDescription), placeholder: "Описание сцены...")
                ProfileTextSection(title: "Место", text: saved($scene.sceneLocations), placeholder: "Локации сцены...")
                timing
                ProfileTextSection(title: "Заметки", text: saved($scene.notes), placeholder: "Заметки к сцене...")
                if let volume { summary(volume) }
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.m)
        }
        .background(Theme.Palette.background)
        .task(id: [scene.updatedAt.timeIntervalSinceReferenceDate, Double(variation), Double(scene.variationsData.count)]) {
            // Первый раз сразу, дальше — когда в наборе пауза
            if volume != nil { try? await Task.sleep(for: .milliseconds(600)) }
            guard !Task.isCancelled else { return }
            let all = scene.variations
            guard !all.isEmpty else { return }
            let text = all[min(max(variation, 0), all.count - 1)].text
            let count = all.count
            let new = await Task.detached(priority: .utility) {
                (words: text.split(whereSeparator: \.isWhitespace).count, characters: text.filter { !$0.isNewline }.count)
            }.value
            guard !Task.isCancelled else { return }
            volume = Volume(words: new.words, characters: new.characters, variations: count)
        }
    }

    private func saved(_ text: Binding<String>) -> Binding<String> {
        Binding(get: { text.wrappedValue }, set: { new in
            guard new != text.wrappedValue else { return }
            text.wrappedValue = new
            DeferredSave.schedule(modelContext)
        })
    }

    // MARK: Статус

    private var statuses: some View {
        FlowLayout(spacing: 4) {
            ForEach(ChapterStatus.allCases, id: \.self) { status in
                let isOn = scene.status == status
                Button {
                    scene.status = status
                    try? modelContext.save()
                } label: {
                    Text(LocalizedStringKey(status.rawValue))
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

    // MARK: Роли

    private var roles: some View {
        let linked = (scene.roles ?? []).sorted { $0.createdAt < $1.createdAt }
        let ids = Set(linked.map(\.id))
        let available = (scene.project?.screenRoles ?? [])
            .filter { !ids.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        return ProfileLinksSection(title: "Роли", addHelp: "Добавить роль", canAdd: !available.isEmpty,
                                   isPicking: $isPickingRole, emptyText: linked.isEmpty ? "Ролей не добавлено" : nil) {
            FlowLayout {
                ForEach(linked) { role in
                    LinkChip(title: role.name, hint: role.role, onOpen: { onOpenRole(role) }) {
                        scene.roles?.removeAll { $0.id == role.id }
                        try? modelContext.save()
                    }
                }
            }
        } picker: {
            LinkPicker(title: "Добавить роль",
                       options: available.map { LinkOption(id: $0.id, title: $0.name, detail: $0.role) }) { id in
                if let role = available.first(where: { $0.id == id }) {
                    scene.roles = (scene.roles ?? []) + [role]
                    try? modelContext.save()
                }
                isPickingRole = false
            }
        }
    }

    // MARK: Хронометраж и объём

    private var timing: some View {
        VStack(alignment: .leading, spacing: 4) {
            ProfileTextSection(title: "Хронометраж", text: saved($scene.timing), placeholder: "Хронометраж сцены...")
            if let volume, volume.words > 0 {
                (volume.minutes < 0.75 ? Text("Меньше минуты по объёму текста")
                                       : Text("Около \(Int(volume.minutes.rounded())) мин по объёму текста"))
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .help("Страница сценария идёт около минуты")
            }
        }
    }

    private func summary(_ volume: Volume) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if volume.variations > 1 {
                Text("Вариация \(min(variation, volume.variations - 1) + 1) из \(volume.variations)")
            }
            HStack(spacing: 4) {
                Text("\(volume.words) слов")
                Text(verbatim: "·")
                Text("\(volume.characters) знаков")
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(Theme.Palette.textSecondary)
        .padding(.top, Theme.Spacing.xxs)
    }
}
