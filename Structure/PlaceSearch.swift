import Foundation

// MARK: - Поиск мест в книге
//
// Результат поиска — место в тексте, а не глава: книга может состоять из одной главы на
// 40 тысяч знаков, и ответ «глава 1» там бесполезен.
//
//  1. Книга режется на фрагменты до 480 токенов. Подряд идущие короткие главы склеиваются:
//     в главе на 100 знаков слишком мало смысла, чтобы её найти.
//  2. Лучшие фрагменты из разных мест книги становятся результатами.
//  3. Внутри каждого находится отрывок примерно в 60 слов, ближайший к запросу. Его видно
//     в подсказке, к нему же переходит редактор. Он же определяет главу, если фрагмент
//     склеен из нескольких.

/// Глава или сцена, по которой идёт поиск.
struct SearchUnit {
    let title: String
    let text: String
    var chapter: Chapter? = nil
    var scene: ScreenScene? = nil
}

/// Фрагмент для вектора и то, из каких кусков каких глав он состоит.
nonisolated struct SearchFragment: Sendable {
    struct Part: Sendable {
        /// Номер главы среди переданных.
        let unit: Int
        let range: NSRange
    }
    let text: String
    let parts: [Part]
}

nonisolated enum ShortUnits {
    /// Главы короче склеиваются с соседними короткими, пока не наберётся joined знаков.
    /// Те же числа стоят в calibrate.py: кривая уверенности рассчитана на такую нарезку.
    static let short = 800
    static let joined = 1_500

    /// Делит номера глав на группы: длинная глава — всегда отдельно.
    static func groups(lengths: [Int]) -> [[Int]] {
        var result: [[Int]] = []
        var pending: [Int] = []
        var size = 0
        func flush() {
            if !pending.isEmpty { result.append(pending) }
            pending = []
            size = 0
        }
        for (i, length) in lengths.enumerated() where length > 0 {
            guard length < short else {
                flush()
                result.append([i])
                continue
            }
            pending.append(i)
            size += length
            if size >= joined { flush() }
        }
        flush()
        return result
    }
}

extension EmbeddingService {

    /// Столько планет ещё читаются на экране.
    private static let maxPlaces = 12

    /// Места книги, подходящие к запросу, лучшие — первыми. Пусто, если поиск отменён.
    /// - Parameter units: главы или сцены в порядке книги.
    func searchPlaces(query: String, units: [SearchUnit], project: UUID,
                      onProgress: (Int, Int) -> Void) async -> [SearchResult] {
        guard isReady, let queryVector = await embed(text: query, isQuery: true) else { return [] }

        // 1. Фрагменты и их оценки
        let slot = VectorSlot(project: project, kind: .chunk)
        let groups = ShortUnits.groups(lengths: units.map {
            $0.text.trimmingCharacters(in: .whitespacesAndNewlines).count
        })
        var fragments: [SearchFragment] = []
        var scores: [FragmentScore] = []
        var length = 0
        for (n, group) in groups.enumerated() {
            onProgress(n, groups.count)
            for fragment in await self.fragments(of: group, in: units) {
                guard !Task.isCancelled else { return [] }
                let size = fragment.text.count
                defer { length += size }
                guard let vector = await vector(for: fragment.text, slot: slot) else { continue }
                fragments.append(fragment)
                scores.append(FragmentScore(cosine: PassageMath.dot(queryVector, vector),
                                            position: Float(length) + Float(size) / 2, length: Float(size)))
            }
        }
        guard !Task.isCancelled else { return [] }
        onProgress(groups.count, groups.count)
        await finishPass(slot, texts: fragments.map(\.text))

        // 2. Лучшие фрагменты из разных мест
        var chosen: [Int] = []
        for i in scores.indices.sorted(by: { scores[$0].cosine > scores[$1].cosine }) {
            guard scores[i].cosine > calibration.searchThreshold, chosen.count < Self.maxPlaces else { break }
            if chosen.allSatisfy({ abs(scores[$0].position - scores[i].position) > calibration.placeSize }) {
                chosen.append(i)
            }
        }
        let confidences = calibration.confidences(scores, bookLength: length)

        // 3. Точный отрывок внутри каждого
        var results: [SearchResult] = []
        var passages: [Int: [NSRange]] = [:]        // глава → её отрывки
        for i in chosen {
            guard let place = await closestPassage(to: queryVector, in: fragments[i], units: units,
                                                   project: project, passages: &passages) else { continue }
            guard !Task.isCancelled else { return [] }
            let unit = units[place.unit]
            let text = (unit.text as NSString).substring(with: place.range)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var result = SearchResult(
                type: unit.scene == nil ? .chapter : .scene,
                title: unit.title.isEmpty ? String(localized: "Без названия") : unit.title,
                snippet: String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200)),
                score: scores[i].cosine, chapter: unit.chapter, scene: unit.scene)
            result.confidence = confidences?[i]
            result.position = BookPosition(unit: place.unit, count: units.count, range: place.range,
                                           length: (unit.text as NSString).length)
            result.jump = unit.chapter.map { TextJump(chapterID: $0.id, range: place.range, text: text) }
            results.append(result)
        }
        return results
    }

    private func fragments(of group: [Int], in units: [SearchUnit]) async -> [SearchFragment] {
        func whole(_ i: Int) -> SearchFragment.Part {
            .init(unit: i, range: NSRange(location: 0, length: (units[i].text as NSString).length))
        }
        if group.count > 1 {
            return [SearchFragment(text: group.map { units[$0].text }.joined(separator: "\n"),
                                   parts: group.map(whole))]
        }
        guard let i = group.first else { return [] }
        let unit = units[i]
        // Название главы помогает поиску, поэтому стоит перед текстом
        let title = unit.title.isEmpty ? "" : unit.title + " "
        let shift = (title as NSString).length
        let end = (unit.text as NSString).length
        return await chunkText(title + unit.text).map { chunk in
            let from = max(0, chunk.range.location - shift)
            let to = min(end, max(from, NSMaxRange(chunk.range) - shift))
            return SearchFragment(text: chunk.chunkText,
                                  parts: [.init(unit: i, range: NSRange(location: from, length: to - from))])
        }
    }

    private func closestPassage(to query: [Float], in fragment: SearchFragment, units: [SearchUnit], project: UUID,
                                passages: inout [Int: [NSRange]]) async -> SearchFragment.Part? {
        var best: (part: SearchFragment.Part, score: Float)? = nil
        for part in fragment.parts {
            let unit = units[part.unit]
            // Делим главу целиком, а не фрагмент: так отрывки совпадают с отрывками «Похожих мест»,
            // и их векторы часто уже готовы. У сцен такого раздела нет — на диск их не пишем.
            if passages[part.unit] == nil {
                let text = unit.text
                passages[part.unit] = await Task.detached { PassageSplitter.split(text) }.value
            }
            let slot = unit.scene == nil ? VectorSlot(project: project, kind: .passage) : nil
            for range in passages[part.unit] ?? [] {
                // Отрывок принадлежит фрагменту, если лежит в нём хотя бы наполовину
                let common = NSIntersectionRange(range, part.range).length
                guard common * 2 >= range.length, common > 0 else { continue }
                let text = (unit.text as NSString).substring(with: range)
                guard let vector = await vector(for: text, slot: slot) else { continue }
                let score = PassageMath.dot(query, vector)
                if score > best?.score ?? -1 { best = (.init(unit: part.unit, range: range), score) }
            }
        }
        return best?.part ?? fragment.parts.first
    }
}
