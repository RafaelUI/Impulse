import SwiftUI
import AppKit

// MARK: - Созвездие
//
// Запрос в центре, найденные места вокруг.
//  • Чем ближе к центру, крупнее и ярче звезда, тем лучше совпадение.
//  • Место на круге — глава, как на часах: первая сверху, дальше по кругу.
//    Одинаковый запрос всегда даёт одинаковую картинку.

struct ConstellationNode: Identifiable, Equatable {
    let id: UUID
    let label: String
    /// Близость к запросу 0...1.
    let closeness: Double
    /// Место в книге. nil — звёзды просто расходятся по кругу.
    var position: BookPosition? = nil

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

// MARK: - Раскладка

struct ConstellationLayout {

    struct Star: Identifiable {
        let node: ConstellationNode
        let center: CGPoint
        let radius: CGFloat
        /// Центр подписи. nil — свободного места не нашлось, подпись видна только при наведении.
        var label: CGPoint? = nil
        var id: UUID { node.id }
    }

    struct Tick: Identifiable {
        let id: Int
        /// Границы главы на круге.
        let start: Double
        let end: Double
        /// Подписан ли номер: когда глав много, видны не все.
        let isNumbered: Bool
        var middle: Double { (start + end) / 2 }
    }

    static let ring: CGFloat = 195
    static let rim: CGFloat = 211
    static let extent: CGFloat = 232
    static let nearest: CGFloat = 58
    static let farthest: CGFloat = 180
    private static let maxLabels = 6

    let stars: [Star]
    let ticks: [Tick]

    static let empty = ConstellationLayout(stars: [], ticks: [])

    private init(stars: [Star], ticks: [Tick]) {
        self.stars = stars
        self.ticks = ticks
    }

    /// `nodes` — лучшие первыми. `labelSize` — размер подписи в координатах созвездия.
    init(_ nodes: [ConstellationNode], labelSize: (String) -> CGSize) {
        let count = nodes.compactMap { $0.position?.count }.max() ?? 0
        let ticks = Self.ticks(count)
        var angles = nodes.enumerated().map { i, node in
            Self.angle(node.position) ?? -.pi / 2 + Double(i) / Double(nodes.count) * 2 * .pi
        }
        let distances = nodes.map { Self.farthest - CGFloat($0.closeness) * (Self.farthest - Self.nearest) }
        let radii = nodes.map { 4.5 + CGFloat($0.closeness) * 8 }

        // Соседей раздвигаем только по кругу: расстояние до центра — это близость, его не трогаем
        for _ in 0 ..< 60 {
            var moved = false
            for i in nodes.indices {
                for j in nodes.indices where j > i {
                    let a = Self.point(angles[i], distances[i]), b = Self.point(angles[j], distances[j])
                    let need = radii[i] + radii[j] + 9
                    let gap = hypot(a.x - b.x, a.y - b.y)
                    guard gap < need else { continue }
                    var turn = (angles[j] - angles[i]).truncatingRemainder(dividingBy: 2 * .pi)
                    if turn > .pi { turn -= 2 * .pi } else if turn < -.pi { turn += 2 * .pi }
                    let step = Double((need - gap) / 2 / min(distances[i], distances[j])) * (turn < 0 ? -1 : 1)
                    angles[i] -= step
                    angles[j] += step
                    moved = true
                }
            }
            if !moved { break }
        }

        var stars = nodes.indices.map {
            Star(node: nodes[$0], center: Self.point(angles[$0], distances[$0]), radius: radii[$0])
        }
        Self.placeLabels(&stars, ticks: ticks, labelSize: labelSize)
        self.stars = stars
        self.ticks = ticks
    }

    /// Подписи лучших звёзд — там, где они не задевают ни звёзды, ни другие подписи.
    private static func placeLabels(_ stars: inout [Star], ticks: [Tick], labelSize: (String) -> CGSize) {
        var taken = stars.map { box($0.center, $0.radius + 2) } + [box(.zero, 26)]
        taken += ticks.filter(\.isNumbered).map { box(point($0.middle, rim), 8) }
        var placed = 0
        for i in stars.indices where placed < maxLabels {
            let star = stars[i], size = labelSize(star.node.label)
            let dy = star.radius + 4 + size.height / 2, dx = star.radius + 5 + size.width / 2
            let options = [CGPoint(x: 0, y: dy), CGPoint(x: 0, y: -dy), CGPoint(x: dx, y: 0), CGPoint(x: -dx, y: 0)]
            for option in options {
                let center = CGPoint(x: star.center.x + option.x, y: star.center.y + option.y)
                let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                  width: size.width, height: size.height)
                guard !taken.contains(where: { $0.intersects(rect) }) else { continue }
                stars[i].label = center
                taken.append(rect.insetBy(dx: -4, dy: -1))
                placed += 1
                break
            }
        }
    }

    private static func ticks(_ count: Int) -> [Tick] {
        guard count > 1 else { return [] }
        let step = [1, 2, 5, 10, 20, 50, 100, 200, 500].first { count / $0 <= 24 } ?? count
        return (0 ..< count).map { i in
            Tick(id: i, start: angle(i, 0, count), end: angle(i, 1, count),
                 isNumbered: step == 1 || (i + 1) % step == 0)
        }
    }

    private static func angle(_ position: BookPosition?) -> Double? {
        guard let position, position.count > 0 else { return nil }
        return angle(position.unit, position.share, position.count)
    }

    private static func angle(_ unit: Int, _ share: Double, _ count: Int) -> Double {
        -.pi / 2 + (Double(unit) + share) / Double(count) * 2 * .pi
    }

    static func point(_ angle: Double, _ distance: CGFloat) -> CGPoint {
        CGPoint(x: cos(angle) * distance, y: sin(angle) * distance)
    }

    static func box(_ center: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
    }
}

// MARK: - Плавное выделение

/// Насколько выделен каждый элемент, 0...1. Прежний гаснет, пока новый разгорается,
/// а прерванный на полпути продолжает с того же места.
struct HighlightLevels<Key: Hashable> {
    static var duration: Double { 0.22 }

    private struct Change {
        let from: Double
        let to: Double
        let start: Double
    }

    private var changes: [Key: Change] = [:]

    /// Элементы, которые ещё хоть немного выделены.
    var keys: [Key] { Array(changes.keys) }

    func level(_ key: Key, at t: Double) -> Double {
        guard let change = changes[key] else { return 0 }
        let x = min(max((t - change.start) / Self.duration, 0), 1)
        return change.from + (change.to - change.from) * x * x * (3 - 2 * x)
    }

    mutating func select(_ key: Key?, at t: Double, animated: Bool) {
        changes = changes.filter { $0.value.to > 0 || t - $0.value.start < Self.duration }
        let start = animated ? t : t - Self.duration
        for (old, change) in changes where old != key && change.to > 0 {
            changes[old] = Change(from: level(old, at: t), to: 0, start: start)
        }
        if let key, changes[key]?.to != 1 {
            changes[key] = Change(from: level(key, at: t), to: 1, start: start)
        }
    }
}

// MARK: - ConstellationView

struct ConstellationView: View {
    let nodes: [ConstellationNode]
    /// Есть ли запрос: от этого зажигается центр.
    let isActive: Bool
    /// Идёт поиск; `progress` — какая часть книги уже просмотрена.
    var isProcessing: Bool = false
    var progress: Double = 1
    /// Звезда под курсором или строка списка, на которую навели.
    var highlighted: UUID? = nil
    var onHover: (UUID?) -> Void = { _ in }
    var onSelect: (UUID) -> Void = { _ in }

    private enum Phase: Equatable {
        case still
        case flying(since: Double)
        case returning(since: Double)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var layout = ConstellationLayout.empty
    @State private var phase: Phase = .still
    @State private var phaseTask: Task<Void, Never>? = nil
    @State private var activeSince: Double = 0
    @State private var hovered: UUID? = nil

    // Глава отдельно от звезды: при переходе между звёздами одной главы дуга стоит на месте
    @State private var starLevels = HighlightLevels<UUID>()
    @State private var chapterLevels = HighlightLevels<Int>()
    @State private var isHighlighting = false
    @State private var highlightTask: Task<Void, Never>? = nil

    @State private var pan: CGSize = .zero
    @State private var panBase: CGSize = .zero
    @State private var zoom: CGFloat = 1
    @State private var zoomBase: CGFloat = 1

    private static let flight = 0.55, stagger = 0.045
    private static let comeback = 0.3, comebackStagger = 0.02

    private var isMoved: Bool { pan != .zero || zoom != 1 }

    var body: some View {
        GeometryReader { geo in
            let fit = Self.fit(geo.size)
            TimelineView(.animation(minimumInterval: phase == .still && !isHighlighting ? 1.0 / 30 : nil,
                                    paused: !isActive && phase == .still && !isHighlighting)) { timeline in
                Canvas { ctx, size in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    ctx.translateBy(x: size.width / 2 + pan.width, y: size.height / 2 + pan.height)
                    ctx.scaleBy(x: fit * zoom, y: fit * zoom)
                    drawRings(ctx, t: t, fit: fit)
                    drawBeam(ctx, t: t)
                    drawQuery(ctx, t: t)
                    drawStars(ctx, t: t, fit: fit)
                }
                .onContinuousHover { hover($0, size: geo.size) }
            }
            .pointerStyle(hovered == nil ? nil : .link)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { pan = panBase + $0.translation }
                    .onEnded { _ in panBase = pan }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { zoom = min(max(zoomBase * $0.magnification, 0.4), 4) }
                    .onEnded { _ in zoomBase = zoom }
            )
            .simultaneousGesture(TapGesture().onEnded { if let hovered { onSelect(hovered) } })
            .onAppear { layout = makeLayout(nodes, fit: fit) }
            .onChange(of: fit) { _, fit in if phase == .still { layout = makeLayout(nodes, fit: fit) } }
            .onChange(of: nodes) { _, new in show(new, fit: fit) }
            .onChange(of: highlighted) { _, id in highlight(id) }
            .onChange(of: isActive, initial: true) { _, active in
                activeSince = active ? Date().timeIntervalSinceReferenceDate : 0
            }
        }
        .clipped()
        .overlay(alignment: .bottomTrailing) {
            if isMoved {
                Button {
                    withAnimation(.spring(duration: 0.35)) { pan = .zero; zoom = 1 }
                    panBase = .zero
                    zoomBase = 1
                } label: {
                    Text("Показать всё")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .padding(.horizontal, Theme.Spacing.s)
                        .frame(height: 30)
                }
                .buttonStyle(GlassCapsuleButtonStyle())
                .padding(Theme.Spacing.m)
            }
        }
        // Всё то же самое есть в списке слева
        .accessibilityHidden(true)
    }

    // MARK: Раскладка и полёт

    /// Круг занимает всё свободное место.
    private static func fit(_ size: CGSize) -> CGFloat {
        min(max(min(size.width, size.height) / 2 / ConstellationLayout.extent, 0.5), 1.8)
    }

    /// Подписи одного размера на экране при любой величине окна.
    private static func fontSize(_ fit: CGFloat) -> CGFloat { 12 / fit }

    private func makeLayout(_ nodes: [ConstellationNode], fit: CGFloat) -> ConstellationLayout {
        let font = NSFont.systemFont(ofSize: Self.fontSize(fit), weight: .medium)
        return ConstellationLayout(nodes) { ($0 as NSString).size(withAttributes: [.font: font]) }
    }

    private func show(_ new: [ConstellationNode], fit: CGFloat) {
        phaseTask?.cancel()
        hovered = nil
        let now = Date().timeIntervalSinceReferenceDate
        if new.isEmpty {
            guard !layout.stars.isEmpty, !reduceMotion else { layout = .empty; phase = .still; return }
            // Уже летят к центру — пусть долетают
            if case .returning = phase {} else { phase = .returning(since: now) }
            run(Self.comeback + Double(layout.stars.count) * Self.comebackStagger) { layout = .empty }
        } else {
            layout = makeLayout(new, fit: fit)
            guard !reduceMotion else { phase = .still; return }
            phase = .flying(since: now)
            run(Self.flight + Double(new.count) * Self.stagger) {}
        }
    }

    private func highlight(_ id: UUID?) {
        let now = Date().timeIntervalSinceReferenceDate
        starLevels.select(id, at: now, animated: !reduceMotion)
        chapterLevels.select(layout.stars.first { $0.id == id }?.node.position?.unit, at: now, animated: !reduceMotion)
        isHighlighting = true
        highlightTask?.cancel()
        highlightTask = Task {
            try? await Task.sleep(for: .seconds(HighlightLevels<UUID>.duration + 0.05))
            guard !Task.isCancelled else { return }
            isHighlighting = false
        }
    }

    private func run(_ duration: Double, then finish: @escaping () -> Void) {
        phaseTask = Task {
            try? await Task.sleep(for: .seconds(duration + 0.05))
            guard !Task.isCancelled else { return }
            finish()
            phase = .still
        }
    }

    /// Какую часть пути от центра прошла звезда и насколько она видна.
    private func flight(_ i: Int, t: Double) -> (path: CGFloat, opacity: Double) {
        switch phase {
        case .still:
            return (1, 1)
        case .flying(let start):
            let time = t - start - Double(i) * Self.stagger
            return (spring(time / Self.flight), min(max(time / 0.2, 0), 1))
        case .returning(let start):
            // Дальние улетают первыми
            let time = t - start - Double(layout.stars.count - 1 - i) * Self.comebackStagger
            let path = 1 - min(max(time / Self.comeback, 0), 1)
            return (CGFloat(path * path), path)
        }
    }

    /// Плавный выход с лёгким перелётом.
    private func spring(_ x: Double) -> CGFloat {
        let x = min(max(x, 0), 1)
        return CGFloat(1 - pow(1 - x, 3) + sin(x * .pi) * 0.1)
    }

    // MARK: Рисунок

    private func drawRings(_ ctx: GraphicsContext, t: Double, fit: CGFloat) {
        let ring = ConstellationLayout.ring
        for r in [ring * 0.36, ring * 0.66] {
            ctx.stroke(Path(ellipseIn: ConstellationLayout.box(.zero, r)),
                       with: .color(Theme.Palette.textSecondary.opacity(0.16)),
                       style: StrokeStyle(lineWidth: 0.6, dash: [3, 7]))
        }
        ctx.stroke(Path(ellipseIn: ConstellationLayout.box(.zero, ring)),
                   with: .color(Theme.Palette.border), lineWidth: 0.8)

        guard !layout.ticks.isEmpty else { return }
        let visible: Double = if case .returning = phase { 0.4 } else { 1 }
        let chapters = chapterLevels.keys.filter(layout.ticks.indices.contains)
            .map { (tick: layout.ticks[$0], level: chapterLevels.level($0, at: t)) }
            .filter { $0.level > 0.01 }
        if layout.ticks.count <= 60 {
            var marks = Path()
            for tick in layout.ticks {
                marks.move(to: ConstellationLayout.point(tick.start, ring - 4))
                marks.addLine(to: ConstellationLayout.point(tick.start, ring + 4))
            }
            ctx.stroke(marks, with: .color(Theme.Palette.textSecondary.opacity(0.45 * visible)), lineWidth: 0.8)
        }
        // Дуга главы раскрывается от середины
        for (tick, level) in chapters {
            let half = (tick.end - tick.start) / 2 * level
            var arc = Path()
            arc.addArc(center: .zero, radius: ring, startAngle: .radians(tick.middle - half),
                       endAngle: .radians(tick.middle + half), clockwise: false)
            ctx.stroke(arc, with: .color(Theme.Palette.accent.opacity(level)), lineWidth: 1.6)
        }

        func number(_ tick: ConstellationLayout.Tick, _ color: Color, _ weight: Font.Weight) {
            ctx.draw(
                Text(verbatim: "\(tick.id + 1)")
                    .font(.system(size: Self.fontSize(fit) * 0.92, weight: weight).monospacedDigit())
                    .foregroundStyle(color),
                at: ConstellationLayout.point(tick.middle, ConstellationLayout.rim))
        }
        for tick in layout.ticks where tick.isNumbered {
            // Уступает место номеру выделенной главы — своему золотому или соседнему
            let spot = ConstellationLayout.point(tick.middle, ConstellationLayout.rim)
            let hidden = chapters.filter {
                let other = ConstellationLayout.point($0.tick.middle, ConstellationLayout.rim)
                return $0.tick.id == tick.id || (!$0.tick.isNumbered && hypot(spot.x - other.x, spot.y - other.y) < 18)
            }.map(\.level).max() ?? 0
            if hidden < 0.99 { number(tick, Theme.Palette.textSecondary.opacity(visible * (1 - hidden)), .regular) }
        }
        for (tick, level) in chapters { number(tick, Theme.Palette.accent.opacity(level), .semibold) }
    }

    /// Луч от запроса к выделенной звезде: дорастает до неё и втягивается обратно.
    private func drawBeam(_ ctx: GraphicsContext, t: Double) {
        for (i, star) in layout.stars.enumerated() {
            let level = starLevels.level(star.id, at: t)
            guard level > 0.01 else { continue }
            let (path, opacity) = flight(i, t: t)
            var line = Path()
            line.move(to: .zero)
            line.addLine(to: CGPoint(x: star.center.x * path * level, y: star.center.y * path * level))
            ctx.stroke(line, with: .color(Theme.Palette.accent.opacity(0.55 * opacity * level)), lineWidth: 0.9)
        }
    }

    private func drawStars(_ ctx: GraphicsContext, t: Double, fit: CGFloat) {
        // Выделенные — поверх остальных
        let order = layout.stars.enumerated()
            .map { (index: $0.offset, star: $0.element, level: starLevels.level($0.element.id, at: t)) }
            .sorted { ($0.level, -$0.index) < ($1.level, -$1.index) }
        for (i, star, level) in order { drawStar(ctx, star, i, level: level, t: t, fit: fit) }
    }

    private func drawStar(_ ctx: GraphicsContext, _ star: ConstellationLayout.Star, _ i: Int,
                          level: Double, t: Double, fit: CGFloat) {
        let accent = Theme.Palette.accent
        let (path, opacity) = flight(i, t: t)
        guard opacity > 0.01 else { return }
        let center = CGPoint(x: star.center.x * path, y: star.center.y * path)
        let r = star.radius * (0.4 + 0.6 * min(path, 1)) + CGFloat(level)
        let c = star.node.closeness
        if c > 0.7 {
            var glow = ctx
            glow.addFilter(.blur(radius: 7))
            glow.fill(Path(ellipseIn: ConstellationLayout.box(center, r * 1.8)),
                      with: .color(accent.opacity(0.28 * c * opacity)))
        }
        if level > 0.01 {
            ctx.fill(Path(ellipseIn: ConstellationLayout.box(center, r + 4 * CGFloat(level))),
                     with: .color(accent.opacity(0.25 * level * opacity)))
        }
        let disc = Path(ellipseIn: ConstellationLayout.box(center, r))
        // Непрозрачная подложка, чтобы сквозь тусклую звезду не просвечивали линии
        let base = 0.35 + 0.65 * c
        ctx.fill(disc, with: .color(Theme.Palette.background.opacity(opacity)))
        ctx.fill(disc, with: .color(accent.opacity((base + (1 - base) * level) * opacity)))

        guard path > 0.7 else { return }
        let shown = min(Double(path - 0.7) / 0.3, 1) * opacity
        if let label = star.label, level < 0.99 {
            drawLabel(ctx, star.node.label, at: label, fit: fit,
                      color: Theme.Palette.textPrimary.opacity((0.55 + 0.35 * c) * shown * (1 - level)))
        }
        guard level > 0.01 else { return }
        let size = ctx.resolve(text(star.node.label, fit: fit)).measure(in: CGSize(width: 1000, height: 100))
        let spot = star.label ?? CGPoint(x: star.center.x, y: star.center.y + star.radius + 7 + size.height / 2)
        let plate = CGRect(x: spot.x - size.width / 2, y: spot.y - size.height / 2, width: size.width, height: size.height)
            .insetBy(dx: -4 / fit, dy: -1 / fit)
        ctx.fill(Path(roundedRect: plate, cornerRadius: 5 / fit), with: .color(Theme.Palette.background.opacity(0.9 * level)))
        drawLabel(ctx, star.node.label, at: spot, fit: fit, color: accent.opacity(shown * level))
    }

    private func text(_ string: String, fit: CGFloat) -> Text {
        Text(verbatim: string).font(.system(size: Self.fontSize(fit), weight: .medium))
    }

    private func drawLabel(_ ctx: GraphicsContext, _ string: String, at point: CGPoint, fit: CGFloat, color: Color) {
        ctx.draw(text(string, fit: fit).foregroundStyle(color), at: point)
    }

    private func drawQuery(_ ctx: GraphicsContext, t: Double) {
        let accent = Theme.Palette.accent
        guard isActive, activeSince > 0 else {
            ctx.fill(Path(ellipseIn: ConstellationLayout.box(.zero, 9)), with: .color(accent.opacity(0.22)))
            return
        }
        // Разгорается за полсекунды, а во время поиска — по мере чтения книги
        let ready = min(max((t - activeSince) / 0.5, 0), 1)
        let light = ready * (isProcessing ? 0.35 + 0.5 * progress : 1)
        let pulse = sin(t * 2) * 0.5 + 0.5
        let r = 9 + CGFloat(light * (1.5 + pulse * 1.5))

        var outer = ctx
        outer.addFilter(.blur(radius: 10))
        outer.fill(Path(ellipseIn: ConstellationLayout.box(.zero, r * 2.6)),
                   with: .color(accent.opacity((0.16 + pulse * 0.05) * light)))
        var inner = ctx
        inner.addFilter(.blur(radius: 5))
        inner.fill(Path(ellipseIn: ConstellationLayout.box(.zero, r * 1.5)),
                   with: .color(accent.opacity((0.32 + pulse * 0.1) * light)))
        ctx.fill(Path(ellipseIn: ConstellationLayout.box(.zero, r)), with: .color(accent.opacity(0.22 + 0.78 * light)))
    }

    // MARK: Наведение

    private func hover(_ phase: HoverPhase, size: CGSize) {
        var hit: UUID? = nil
        if case .active(let location) = phase, self.phase == .still {
            let scale = Self.fit(size) * zoom
            let p = CGPoint(x: (location.x - size.width / 2 - pan.width) / scale,
                            y: (location.y - size.height / 2 - pan.height) / scale)
            hit = layout.stars
                .map { (id: $0.id, gap: hypot($0.center.x - p.x, $0.center.y - p.y) - $0.radius) }
                .filter { $0.gap < 9 }
                .min { $0.gap < $1.gap }?.id
        }
        guard hit != hovered else { return }
        hovered = hit
        onHover(hit)
    }
}

private func + (a: CGSize, b: CGSize) -> CGSize {
    CGSize(width: a.width + b.width, height: a.height + b.height)
}
