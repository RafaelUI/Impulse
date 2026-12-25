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
    /// Текст в шапке списка стоит на 2 pt ниже середины — повторяем.
    static let headerInset: CGFloat = 4

    private static var cache: [String: CGFloat] = [:]

    /// Ширина названия под точкой.
    static func labelWidth(_ title: String) -> CGFloat {
        if let width = cache[title] { return width }
        let text = title.isEmpty ? "Без названия" : title
        let font = NSFont.preferredFont(forTextStyle: .callout)
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 10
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
            dot: item.dot,
            showsLabel: columnWidth >= TimelineLayout.labelThreshold,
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

//
// Рамка всегда означает длительность: она есть только у длинных событий.

private struct TimelineChip: View {
    let title: String
    let note: String
    /// Место точки; nil — длинное событие.
    let dot: CGFloat?
    let showsLabel: Bool
    let isSelected: Bool
    let isDragging: Bool
    let width: CGFloat
    let onSelect: () -> Void
    let onDrag: (TimelineDrag.Kind, CGFloat) -> Void
    let onDrop: (TimelineDrag.Kind, CGFloat) -> Void
    let onShorten: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    private var isRange: Bool { dot == nil }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let dot { point(at: dot) } else { bar }
        }
        .frame(width: width, height: TimelineLayout.chipHeight, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .gesture(dragGesture(.move))
        .overlay(alignment: .topLeading) { if isRange { edge(.start) } }
        // Одна и та же ручка у короткого и длинного: событие меняет вид, не обрывая жест
        .overlay(alignment: .topLeading) {
            edge(.end).offset(x: dot.map { $0 + 5 } ?? width - 9)
        }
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

    private var isActive: Bool { isSelected || isDragging }

    private var label: some View {
        (title.isEmpty ? Text("Без названия") : Text(verbatim: title))
            .font(.callout)
            .foregroundStyle(isActive ? Theme.Palette.accent
                             : title.isEmpty ? Theme.Palette.textSecondary : Theme.Palette.textPrimary)
            .lineLimit(1)
    }

    private func point(at x: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Circle()
                .fill(Theme.Palette.accent.opacity(isActive ? 0.3 : isHovered ? 0.18 : 0))
                .frame(width: 14, height: 14)
                .offset(x: x - 7, y: -3)
            Circle()
                .fill(Theme.Palette.accent)
                .frame(width: 7, height: 7)
                .offset(x: x - 3.5, y: 0.5)
            if showsLabel {
                label
                    .frame(width: width)
                    .offset(y: 11)
            }
        }
    }

    private var bar: some View {
        HStack(spacing: 6) {
            Capsule()
                .fill(Theme.Palette.accent)
                .frame(width: 3, height: 14)
            if width > 50 { label }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Spacing.xs)
        .frame(width: width, height: TimelineLayout.chipHeight)
        .background {
            shape.fill(Theme.Palette.surface)
            if isSelected { shape.fill(Theme.Palette.accent.opacity(0.14)) }
        }
        .overlay(shape.strokeBorder(isActive ? Theme.Palette.accent
                                    : isHovered ? Theme.Palette.accent.opacity(0.4) : Theme.Palette.border, lineWidth: 1))
    }

    /// Край, за который событие растягивают. Слева ручкой служит сама золотая черта.
    private func edge(_ kind: TimelineDrag.Kind) -> some View {
        let isVisible = kind == .end && (isHovered || isSelected)
        return Capsule()
            .fill(Theme.Palette.accent.opacity(isVisible ? 0.7 : 0))
            .frame(width: 2, height: isRange ? 12 : 8)
            .frame(width: isRange && kind == .start ? 12 : 9, height: isRange ? TimelineLayout.chipHeight : 9)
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
    /// Главу перетащили: номер и новое место.
    let onMove: (Int, Int) -> Void

    @State private var reorder: TimelineReorder? = nil

    private var sizes: [CGFloat] { Array(repeating: columnWidth, count: columns.count) }

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: TimelineMetrics.headerHeight)
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(visible, id: \.self) { i in
                        cell(i)
                            .frame(width: columnWidth, height: TimelineMetrics.headerHeight)
                            .overlay(alignment: .trailing) {
                                Rectangle().fill(Theme.Palette.border.opacity(0.6)).frame(width: 1)
                            }
                            .offset(x: CGFloat(i) * columnWidth + 0.5 + (reorder?.index == i ? reorder!.shift : 0))
                            .zIndex(reorder?.index == i ? 1 : 0)
                    }
                    if let reorder, reorder.target(sizes: sizes) != reorder.index {
                        Capsule()
                            .fill(Theme.Palette.accent)
                            .frame(width: 3, height: TimelineMetrics.headerHeight - 12)
                            .offset(x: reorder.insertion(sizes: sizes) - 1.5, y: 6)
                            .zIndex(2)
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

    @ViewBuilder
    private func cell(_ i: Int) -> some View {
        if i < columns.count {
            TimelineHeaderCell(
                number: i + 1,
                title: columns.items[i].title,
                showsTitle: columnWidth >= TimelineLayout.labelThreshold,
                // Номера в очень узких главах слиплись бы — оставляем каждый пятый
                showsNumber: columnWidth >= 26 || (i + 1).isMultiple(of: 5),
                isMoving: reorder?.index == i,
                onOpen: { onOpen(columns.items[i].id) },
                onDrag: { reorder = TimelineReorder(index: i, shift: $0) },
                onDrop: { shift in
                    let target = TimelineReorder(index: i, shift: shift).target(sizes: sizes)
                    reorder = nil
                    if target != i { onMove(i, target) }
                }
            )
        } else if let orphanTitle {
            Text(orphanTitle)
                .font(.callout)
                .foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.s)
                .padding(.top, TimelineMetrics.headerInset)
        }
    }

    /// Рисуем только то, что видно: глав могут быть сотни.
    private var visible: [Int] {
        let total = columns.count + (orphanTitle == nil ? 0 : 1)
        let first = max(Int(scroll.offset.x / columnWidth) - 1, 0)
        let last = min(Int((scroll.offset.x + max(scroll.viewport.width, 2000)) / columnWidth) + 1, total)
        var result = first < last ? Array(first..<last) : []
        // Главу, которую тянут, не убираем, даже если её место уехало за край
        if let index = reorder?.index, !result.contains(index) { result.append(index) }
        return result
    }
}

private struct TimelineHeaderCell: View {
    let number: Int
    let title: String
    let showsTitle: Bool
    let showsNumber: Bool
    let isMoving: Bool
    let onOpen: () -> Void
    let onDrag: (CGFloat) -> Void
    let onDrop: (CGFloat) -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: showsNumber ? "\(number)" : "")
                .monospacedDigit()
                .fixedSize()
                .foregroundStyle(isHovered && !showsTitle ? Theme.Palette.accent : Theme.Palette.textSecondary)
            if showsTitle {
                (title.isEmpty ? Text("Без названия") : Text(verbatim: title))
                    .foregroundStyle(isHovered || isMoving ? Theme.Palette.accent : Theme.Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .font(.callout)
        .padding(.horizontal, showsTitle ? Theme.Spacing.s : 0)
        .padding(.top, TimelineMetrics.headerInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isMoving ? Theme.Palette.surface : Color.clear)
        .opacity(isMoving ? 0.9 : 1)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onOpen)
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { onDrag($0.translation.width) }
                .onEnded { onDrop($0.translation.width) }
        )
        .help(Text(verbatim: title))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(number). \(title)"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onOpen)
    }
}

// MARK: - Масштаб

struct TimelineScaleSlider: View {
    @Binding var scale: CGFloat
    /// Масштаб, при котором видна вся книга.
    let fit: CGFloat

    /// У длинной книги «всё» мельче обычного минимума.
    private var range: ClosedRange<CGFloat> { min(0.25, fit)...4 }
    private var isFit: Bool { abs(scale - fit) < 0.005 }

    var body: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { scale = isFit ? 1 : fit }
            } label: {
                GlassToolbarIcon("arrow.left.and.right", isActive: isFit, size: 28, iconSize: 12,
                                 foreground: Theme.Palette.textSecondary, glass: false)
            }
            .buttonStyle(PressButtonStyle())
            .help("Показать всё")
            .accessibilityLabel(Text("Показать всё"))
            step("minus", by: -0.25)
            Slider(value: $scale, in: range)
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
        Button { scale = min(max(scale + delta, range.lowerBound), range.upperBound) } label: {
            GlassToolbarIcon(icon, size: 28, iconSize: 12, foreground: Theme.Palette.textSecondary, glass: false)
        }
        .buttonStyle(PressButtonStyle())
    }
}
