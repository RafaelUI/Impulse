import SwiftUI
import AppKit

// MARK: - Прокрутка
//
// Отдельный объект, а не @State полотна: сдвиг меняется на каждом кадре, и читать его должны
// только шапка и список линий, а не всё полотно с событиями.

@Observable
final class TimelineScroll {
    var offset: CGPoint = .zero
    var viewport: CGSize = .zero
}

enum TimelineMetrics {
    /// Как у шапки списка слева.
    static let headerHeight: CGFloat = 44

    private static var cache: [String: CGFloat] = [:]

    /// Ширина короткой метки: точка, название и поля.
    static func labelWidth(_ title: String) -> CGFloat {
        if let width = cache[title] { return width }
        let text = title.isEmpty ? "Без названия" : title
        let font = NSFont.preferredFont(forTextStyle: .callout)
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 34
        if cache.count > 2000 { cache.removeAll() }
        cache[title] = width
        return width
    }
}

// MARK: - Полотно

struct TimelineCanvas: View {
    let rows: [TimelineRow]
    let columns: TimelineColumns
    let columnWidth: CGFloat
    /// Показана ли колонка «Без главы».
    let showsOrphans: Bool
    let scroll: TimelineScroll
    @Binding var position: ScrollPosition
    @Binding var selection: UUID?
    @Binding var drag: TimelineDrag?
    let onCreate: (_ track: UUID, _ position: CGFloat) -> Void
    let onDrop: (TimelineDrag) -> Void
    let onNudge: (CGFloat) -> Void
    let onShorten: (UUID) -> Void
    let onDelete: (UUID) -> Void

    @FocusState private var isFocused: Bool
    @State private var pointer = PointerBox()

    /// Последнее место курсора — для «Новое событие» в контекстном меню. Класс, чтобы
    /// движение мыши не перерисовывало полотно.
    private final class PointerBox { var point: CGPoint = .zero }

    private var columnCount: Int { columns.count + (showsOrphans ? 1 : 0) }
    private var width: CGFloat { CGFloat(columnCount) * columnWidth }
    private var height: CGFloat { rows.last.map { $0.y + $0.height } ?? 0 }

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: max(width + 40, geo.size.width), height: max(height, geo.size.height))

            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    background
                    grid(size)
                    ForEach(rows) { row in
                        ForEach(row.items) { item in
                            chip(item, in: row)
                        }
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .coordinateSpace(.named("timeline"))
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGRect.self) { CGRect(origin: $0.contentOffset, size: $0.containerSize) } action: { _, rect in
                scroll.offset = rect.origin
                scroll.viewport = rect.size
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            guard selection != nil else { return .ignored }
            onNudge((press.key == .leftArrow ? -4 : 4) / columnWidth)
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard let selection else { return .ignored }
            onDelete(selection)
            return .handled
        }
        .onKeyPress(.escape) {
            guard selection != nil else { return .ignored }
            selection = nil
            return .handled
        }
    }

    // MARK: Фон

    private var background: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2, coordinateSpace: .named("timeline")) { create(at: $0) }
            .simultaneousGesture(TapGesture().onEnded {
                isFocused = true
                selection = nil
            })
            .onContinuousHover(coordinateSpace: .named("timeline")) { phase in
                if case .active(let point) = phase { pointer.point = point }
            }
            .contextMenu {
                Button("Новое событие") { create(at: pointer.point) }
                    .disabled(rows.isEmpty)
            }
    }

    private func create(at point: CGPoint) {
        guard let row = rows.first(where: { point.y >= $0.y && point.y < $0.y + $0.height }) else { return }
        onCreate(row.id, min(max(point.x / columnWidth, 0), CGFloat(columnCount) - 0.001))
    }

    private func grid(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(1..<max(columnCount + 1, 2), id: \.self) { i in
                Rectangle()
                    .frame(width: 1, height: size.height)
                    .offset(x: CGFloat(i) * columnWidth)
            }
            ForEach(rows) { row in
                Rectangle()
                    .frame(width: size.width, height: 1)
                    .offset(y: row.y + row.height - 1)
            }
        }
        .foregroundStyle(Theme.Palette.border.opacity(0.6))
        .allowsHitTesting(false)
    }

    // MARK: Событие

    private func chip(_ item: TimelineRow.Item, in row: TimelineRow) -> some View {
        let id = item.event.id
        return TimelineChip(
            title: item.event.node.title,
            note: item.event.node.note,
            isRange: item.event.end != nil,
            isSelected: selection == id,
            isDragging: drag?.eventID == id,
            width: item.width,
            onSelect: {
                isFocused = true
                selection = id
            },
            onDrag: { kind, shift in
                drag = TimelineDrag(eventID: id, kind: kind, delta: shift / columnWidth)
            },
            onDrop: { kind, shift in
                onDrop(TimelineDrag(eventID: id, kind: kind, delta: shift / columnWidth))
                drag = nil
            },
            onShorten: { onShorten(id) },
            onDelete: { onDelete(id) }
        )
        .offset(x: item.x, y: row.y + TimelineLayout.padding + CGFloat(item.lane) * TimelineLayout.laneStep)
        .zIndex(drag?.eventID == id || selection == id ? 1 : 0)
    }
}

// MARK: - Метка события

private struct TimelineChip: View {
    let title: String
    let note: String
    let isRange: Bool
    let isSelected: Bool
    let isDragging: Bool
    let width: CGFloat
    let onSelect: () -> Void
    let onDrag: (TimelineDrag.Kind, CGFloat) -> Void
    let onDrop: (TimelineDrag.Kind, CGFloat) -> Void
    let onShorten: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 6) {
            Capsule()
                .fill(Theme.Palette.accent)
                .frame(width: isRange ? 3 : 6, height: isRange ? 14 : 6)
            (title.isEmpty ? Text("Без названия") : Text(verbatim: title))
                .font(.callout)
                .foregroundStyle(isSelected ? Theme.Palette.accent
                                 : title.isEmpty ? Theme.Palette.textSecondary : Theme.Palette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Spacing.xs)
        .frame(width: width, height: TimelineLayout.chipHeight)
        .background {
            shape.fill(Theme.Palette.surface)
            if isSelected { shape.fill(Theme.Palette.accent.opacity(0.14)) }
        }
        .overlay(shape.strokeBorder(border, lineWidth: 1))
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
        .gesture(dragGesture(.move))
        .overlay(alignment: .leading) { if isRange { handle(.start) } }
        .overlay(alignment: .trailing) { handle(.end) }
        .onHover { isHovered = $0 }
        .help(Text(verbatim: note.isEmpty ? title : "\(title)\n\n\(TextPreview.snippet(note))"))
        .contextMenu {
            if isRange { Button("Сделать коротким", action: onShorten) }
            Button("Удалить событие", role: .destructive, action: onDelete)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.isEmpty ? Text("Без названия") : Text(verbatim: title))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onSelect)
    }

    private var border: Color {
        if isSelected || isDragging { return Theme.Palette.accent }
        return isHovered ? Theme.Palette.accent.opacity(0.4) : Theme.Palette.border
    }

    /// Край, за который событие растягивают.
    private func handle(_ kind: TimelineDrag.Kind) -> some View {
        Capsule()
            .fill(Theme.Palette.accent.opacity(isHovered || isSelected ? 0.7 : 0))
            .frame(width: 2, height: 12)
            .frame(width: 9, height: TimelineLayout.chipHeight)
            .contentShape(Rectangle())
            .pointerStyle(.frameResize(position: kind == .start ? .leading : .trailing))
            .gesture(dragGesture(kind))
    }

    private func dragGesture(_ kind: TimelineDrag.Kind) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("timeline"))
            .onChanged { onDrag(kind, $0.translation.width) }
            .onEnded { onDrop(kind, $0.translation.width) }
    }
}

// MARK: - Шапка с главами

struct TimelineHeader: View {
    let columns: TimelineColumns
    let columnWidth: CGFloat
    /// nil — все события при главах, лишняя колонка не нужна.
    let orphanTitle: LocalizedStringKey?
    let scroll: TimelineScroll
    let onOpen: (UUID) -> Void

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: TimelineMetrics.headerHeight)
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(visible, id: \.self) { i in
                        Group {
                            if i < columns.count {
                                TimelineHeaderCell(number: i + 1, title: columns.items[i].title) {
                                    onOpen(columns.items[i].id)
                                }
                            } else if let orphanTitle {
                                Text(orphanTitle)
                                    .font(.callout)
                                    .foregroundStyle(Theme.Palette.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, Theme.Spacing.s)
                            }
                        }
                        .frame(width: columnWidth, height: TimelineMetrics.headerHeight)
                        .overlay(alignment: .trailing) {
                            Rectangle().fill(Theme.Palette.border.opacity(0.6)).frame(width: 1)
                        }
                        .offset(x: CGFloat(i) * columnWidth + 0.5)
                    }
                }
                .offset(x: -scroll.offset.x)
            }
            .clipped()
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.Palette.border).frame(height: 1)
            }
    }

    /// Рисуем только то, что видно: глав могут быть сотни.
    private var visible: [Int] {
        let total = columns.count + (orphanTitle == nil ? 0 : 1)
        let first = max(Int(scroll.offset.x / columnWidth) - 1, 0)
        let last = min(Int((scroll.offset.x + max(scroll.viewport.width, 2000)) / columnWidth) + 1, total)
        return first < last ? Array(first..<last) : []
    }
}

private struct TimelineHeaderCell: View {
    let number: Int
    let title: String
    let onOpen: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                Text(verbatim: "\(number)")
                    .monospacedDigit()
                    .foregroundStyle(Theme.Palette.textSecondary)
                (title.isEmpty ? Text("Без названия") : Text(verbatim: title))
                    .foregroundStyle(isHovered ? Theme.Palette.accent : Theme.Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.callout)
            .padding(.horizontal, Theme.Spacing.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(Text(verbatim: title))
    }
}

// MARK: - Масштаб

struct TimelineScaleSlider: View {
    @Binding var scale: CGFloat
    static let range: ClosedRange<CGFloat> = 0.25...4

    var body: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            step("minus", by: -0.25)
            Slider(value: $scale, in: Self.range)
                .controlSize(.small)
                .tint(Theme.Palette.accent)
                .frame(width: 130)
                .accessibilityLabel(Text("Масштаб"))
            step("plus", by: 0.25)
        }
        .padding(.horizontal, Theme.Spacing.xxs)
        .frame(height: 36)
        .glassCapsule()
    }

    private func step(_ icon: String, by delta: CGFloat) -> some View {
        Button { scale = min(max(scale + delta, Self.range.lowerBound), Self.range.upperBound) } label: {
            GlassToolbarIcon(icon, size: 28, iconSize: 12, foreground: Theme.Palette.textSecondary, glass: false)
        }
        .buttonStyle(PressButtonStyle())
    }
}
