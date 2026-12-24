import SwiftUI
import PhotosUI

// MARK: - Карточка персонажа, роли, локации: общие части

/// Прокрутка с колонкой по центру. Ширину задаёт та же настройка, что и в редакторе.
struct ProfilePage<Content: View>: View {
    @ViewBuilder let content: Content
    @AppStorage("editorNarrowColumn") private var narrowColumn = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) { content }
                .frame(maxWidth: narrowColumn ? 640 : .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.vertical, 40)
                .frame(maxWidth: .infinity)
        }
        .background(Theme.Palette.background)
    }
}

// MARK: Строка списка персонажей и ролей

struct PersonRow: View {
    let name: String
    let role: String
    let photoData: Data?
    var isSelected: Bool = false

    var body: some View {
        HStack(spacing: Theme.Spacing.s - 2) {
            Group {
                if let data = photoData, let image = PlatformImage(data: data) {
                    Image(platformImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    // Золотой — только у открытого персонажа
                    ZStack {
                        isSelected ? Theme.Palette.accent.opacity(0.2) : Theme.Palette.textPrimary.opacity(0.08)
                        Text(name.prefix(1).uppercased())
                            .font(.body.weight(.medium))
                            .foregroundStyle(isSelected ? Theme.Palette.accent : Theme.Palette.textSecondary)
                    }
                }
            }
            .frame(width: 32, height: 32)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.body)
                    .foregroundStyle(isSelected ? Theme.Palette.accent : Theme.Palette.textPrimary)
                if !role.isEmpty {
                    Text(role)
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
            }
            .lineLimit(1)
        }
        .help(Text(verbatim: role))
    }
}

// MARK: Фото

/// Фото или первая буква имени. Нажатие открывает выбор фото.
struct ProfilePhoto: View {
    let photoData: Data?
    let name: String
    @Binding var selection: PhotosPickerItem?
    var size: CGFloat = 96

    @State private var isHovered = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
    }

    var body: some View {
        PhotosPicker(selection: $selection, matching: .images) {
            ZStack {
                if let photoData, let image = PlatformImage(data: photoData) {
                    Image(platformImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                } else {
                    Theme.Palette.accent.opacity(0.14)
                    Text(name.prefix(1).uppercased())
                        .font(.custom("Georgia", size: size * 0.4))
                        .foregroundStyle(Theme.Palette.accent)
                }
                if isHovered {
                    Color.black.opacity(0.45)
                    Image(systemName: "camera")
                        .font(.title2)
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help("Добавить фото")
        .accessibilityLabel(Text("Добавить фото"))
    }
}

// MARK: Раздел с текстом

struct ProfileTextSection: View {
    let title: LocalizedStringKey
    @Binding var text: String
    let placeholder: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.Palette.textSecondary)
            GrowingTextEditor(text: $text, placeholder: placeholder,
                              minHeight: 22, font: .custom("Georgia", size: 15))
                // У текстового поля свой отступ 5 pt — ставим буквы ровно под заголовок
                .padding(.leading, -5)
        }
    }
}

// MARK: Раздел со связями

struct ProfileLinksSection<Content: View, Picker: View>: View {
    let title: LocalizedStringKey
    let addHelp: LocalizedStringKey
    let canAdd: Bool
    @Binding var isPicking: Bool
    /// Показывается вместо содержимого, если связей нет.
    let emptyText: LocalizedStringKey?
    @ViewBuilder let content: Content
    @ViewBuilder let picker: Picker

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.Palette.textSecondary)
                Spacer(minLength: 0)
                ListHeaderButton(icon: "plus", foreground: Theme.Palette.accent, help: addHelp) {
                    isPicking = true
                }
                .disabled(!canAdd)
                .opacity(canAdd ? 1 : 0.35)
                .popover(isPresented: $isPicking, arrowEdge: .bottom) { picker }
            }
            if let emptyText {
                Text(emptyText)
                    .font(.callout)
                    .foregroundStyle(Theme.Palette.textSecondary.opacity(0.7))
            } else {
                content
            }
        }
    }
}

/// Связь: глава, локация или событие. Крестик появляется при наведении,
/// то же действие есть в контекстном меню.
struct LinkChip: View {
    var number: Int? = nil
    var icon: String? = nil
    let title: String
    var hint: String = ""
    var onOpen: (() -> Void)? = nil
    let onRemove: () -> Void

    @State private var isHovered = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous)
    }

    var body: some View {
        Group {
            if let onOpen {
                Button(action: onOpen) { label }.buttonStyle(.plain)
            } else {
                label
            }
        }
        .overlay(alignment: .trailing) {
            if isHovered {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(Theme.Palette.surface, in: shape)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 2)
                .help("Убрать")
                .accessibilityLabel(Text("Убрать"))
            }
        }
        .onHover { isHovered = $0 }
        .help(Text(verbatim: hint))
        .contextMenu { Button("Убрать", action: onRemove) }
    }

    private var label: some View {
        HStack(spacing: 6) {
            if let number {
                Text(verbatim: "\(number)")
                    .monospacedDigit()
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            if let icon {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            (title.isEmpty ? Text("Без названия") : Text(verbatim: title))
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(1)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Theme.Palette.surface, in: shape)
        .overlay(shape.strokeBorder(isHovered ? Theme.Palette.accent.opacity(0.4) : Theme.Palette.border, lineWidth: 1))
        .contentShape(shape)
    }
}

// MARK: События по линиям таймлайна

struct LinkedTrack: Identifiable {
    let track: TimelineTrack
    let nodes: [TimelineNode]
    var id: UUID { track.id }

    /// Линии по порядку, внутри линии — события по времени. Линии без событий пропускаются.
    static func list(in project: WritingProject?, where isLinked: (TimelineNode) -> Bool) -> [LinkedTrack] {
        (project?.timelineTracks ?? [])
            .sorted { $0.orderIndex < $1.orderIndex }
            .compactMap { track in
                let nodes = track.nodes.filter(isLinked).sorted { $0.x < $1.x }
                return nodes.isEmpty ? nil : LinkedTrack(track: track, nodes: nodes)
            }
    }
}

struct LinkedTracksView: View {
    let tracks: [LinkedTrack]
    let onRemove: (TimelineTrack, TimelineNode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s - 2) {
            ForEach(tracks) { item in
                VStack(alignment: .leading, spacing: 5) {
                    (item.track.title.isEmpty ? Text("Без названия") : Text(verbatim: item.track.title))
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                    FlowLayout {
                        ForEach(item.nodes) { node in
                            LinkChip(icon: node.eventType == .range ? "arrow.left.and.right" : nil,
                                     title: node.title, hint: node.note) {
                                onRemove(item.track, node)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: Перенос меток по строкам

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(subviews, width: bounds.width).frames
        for (view, frame) in zip(subviews, frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        for view in subviews {
            let ideal = view.sizeThatFits(.unspecified)
            // Очень длинное название не шире колонки — обрежется многоточием
            let size = CGSize(width: min(ideal.width, width), height: ideal.height)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, x - spacing)
        }
        return (CGSize(width: usedWidth, height: y + rowHeight), frames)
    }
}
