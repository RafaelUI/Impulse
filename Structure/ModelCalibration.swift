import Foundation

// MARK: - Калибровка модели
//
// Косинус сам по себе ничего не говорит человеку: у этой модели 0.45 — уверенное попадание,
// а выглядит как «45 из 100». Шкала зависит от весов, поэтому числа лежат не в коде, а в
// calibration.json рядом с моделью. Его создаёт скрипт calibrate.py на настоящих запросах
// к романам (~/Develop/tests/harrier-270m-lit/scripts); после замены модели его нужно
// запустить снова.

/// Оценка одного отрывка книги.
nonisolated struct FragmentScore: Sendable {
    let cosine: Float
    /// Середина отрывка в знаках от начала книги.
    let position: Float
    /// Длина в знаках.
    let length: Float
}

nonisolated struct ModelCalibration: Decodable, Sendable {

    struct Search: Decodable, Sendable {
        /// Ниже этого косинуса результат не показываем.
        let threshold: Float
        /// Косинус типичного верного ответа.
        let strong: Float
        /// Веса кривой: косинус отрывка, отрыв лучшего от остальных мест книги,
        /// отставание прочих от лучшего, размер книги, длина отрывка, их влияние на отрыв, сдвиг.
        let cosine: Float
        let lead: Float
        let lag: Float
        let size: Float
        let length: Float
        let leadSize: Float
        let leadLength: Float
        let bias: Float
        /// Отрывки ближе этого числа знаков — одно и то же место книги.
        let place: Float
        /// Отрывок такой длины и больше считается полным.
        let full: Float
    }

    /// nil — файла нет: поиск работает, но проценты не показываются.
    let search: Search?
    /// Отрывок с отрывком: «Похожие места».
    let similar: Float
    /// Абзац под курсором с отрывком: «Связанное».
    let related: Float
    /// Абзац под курсором с карточкой персонажа.
    let character: Float

    /// Запасные пороги на случай, если файла нет.
    static let fallback = ModelCalibration(search: nil, similar: 0.70, related: 0.50, character: 0.35)

    var searchThreshold: Float { search?.threshold ?? 0.15 }
    var placeSize: Float { search?.place ?? 2_000 }

    /// Уверенность 0...1 для каждого фрагмента книги, что это именно то место, которое искали.
    /// Как книга поделена на главы, значения не имеет: одна глава на 40 тысяч знаков и
    /// 400 глав по 100 дают примерно одно и то же.
    /// Одного косинуса мало: если на запрос одинаково отвечают пять мест, угадать нужное
    /// трудно, а если одно заметно впереди — почти наверняка это оно.
    func confidences(_ fragments: [FragmentScore], bookLength: Int) -> [Float]? {
        guard let search, let best = fragments.indices.max(by: { fragments[$0].cosine < fragments[$1].cosine })
        else { return nil }
        let top = fragments[best]
        let elsewhere = fragments.filter { abs($0.position - top.position) > search.place }
            .map(\.cosine).max() ?? top.cosine
        let size = log(max(1, Float(bookLength) / search.place))
        return fragments.enumerated().map { i, fragment in
            // У коротких отрывков косинус случайнее, отрыв значит меньше
            let length = log(min(max(fragment.length, 20), search.full) / search.full)
            let gap = i == best
                ? (search.lead + search.leadSize * size + search.leadLength * length) * (top.cosine - elsewhere)
                : search.lag * (top.cosine - fragment.cosine)
            let sum = search.cosine * fragment.cosine + gap + search.size * size + search.length * length + search.bias
            return 1 / (1 + exp(-sum))
        }
    }

    /// Близость 0...1 для полоски: 0 — порог поиска, 1 — типичный верный ответ. В отличие от
    /// уверенности не падает, когда на запрос отвечают сразу несколько мест.
    func strength(_ cosine: Float) -> Float {
        guard let search, search.strong > search.threshold else { return cosine }
        return min(1, max(0.03, (cosine - search.threshold) / (search.strong - search.threshold)))
    }

    static func load(from model: URL) -> ModelCalibration {
        guard let data = try? Data(contentsOf: model.appendingPathComponent("calibration.json")),
              let value = try? JSONDecoder().decode(ModelCalibration.self, from: data) else {
            print("🔎HARRIER calibration.json не найден или повреждён — проценты скрыты")
            return .fallback
        }
        return value
    }
}
