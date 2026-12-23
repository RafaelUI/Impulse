import Foundation
import MLX
import MLXEmbedders
import MLXLMCommon
import NaturalLanguage
import Tokenizers

/// Harrier-OSS 270M (Gemma 3, 8 бит), дообученная на литературе, на MLX.
///
/// - вход переменной длины: паддинг и маска не нужны;
/// - вектор берётся из hiddenStates с последнего токена, им обязан быть <eos>.
///   pooledOutput библиотеки не подходит: он усредняет все токены;
/// - размерность вектора 640.
///
/// Актор: вычисления идут вне главного потока и строго по одному.
actor HarrierEmbedder {

    /// Папка модели в бандле: config.json, model.safetensors, tokenizer.json, tokenizer_config.json.
    static let folderName = "harrier-270m-lit"

    /// <bos> + не больше 698 токенов текста + <eos> — длина, на которой модель обучали.
    private static let maxContentTokens = 698
    private static let bosToken = 2
    private static let eosToken = 1
    private static let queryPrefix = "Instruct: Given a search query, retrieve relevant passages that answer the query\nQuery: "

    private let container: EmbedderModelContainer
    private let tokenizer: any MLXLMCommon.Tokenizer

    /// Векторы уже прочитанных фрагментов: повторный запрос считает только сам запрос.
    private let cache = NSCache<NSString, Vector>()
    /// Они же на диске — для следующих запусков.
    private let store: VectorStore
    /// Нарезка текста на фрагменты. Ключ — сам текст: правка главы сбрасывает только её.
    private let chunkCache = NSCache<NSString, Chunks>()

    private nonisolated final class Vector {
        let values: [Float]
        init(_ values: [Float]) { self.values = values }
    }

    private nonisolated final class Chunks {
        let values: [ChunkWithParent]
        init(_ values: [ChunkWithParent]) { self.values = values }
    }

    init(directory: URL) async throws {
        // Длины фрагментов разные, без лимита MLX копил бы буферы под каждую из них.
        MLX.Memory.cacheLimit = 64 * 1024 * 1024
        container = try await EmbedderModelFactory.shared.loadContainer(
            from: directory, using: HarrierTokenizerLoader())
        tokenizer = await container.tokenizer
        store = VectorStore(
            folder: URL.cachesDirectory.appending(path: "HarrierVectors"),
            fingerprint: VectorStore.fingerprint(ofModelAt: directory),
            dimension: 640)
        cache.countLimit = 20_000   // ~50 МБ векторов
        chunkCache.countLimit = 1_000
    }

    /// Число токенов без служебных <bos> и <eos>.
    func tokenCount(_ text: String) -> Int {
        tokenizer.encode(text: text, addSpecialTokens: false).count
    }

    // MARK: - Фрагменты

    /// Режет текст по предложениям с небольшим перекрытием соседних фрагментов.
    func chunks(of text: String) -> [ChunkWithParent] {
        let key = text as NSString
        if let hit = chunkCache.object(forKey: key) { return hit.values }
        let result = split(text)
        chunkCache.setObject(Chunks(result), forKey: key)
        return result
    }

    private func split(
        _ text: String,
        maxContentTokens: Int = 480,
        overlapBudget: Int = 65
    ) -> [ChunkWithParent] {
        let nlTokenizer = NLTokenizer(unit: .sentence)
        nlTokenizer.string = text

        var sentences: [(text: String, range: NSRange)] = []
        nlTokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let s = Self.cleaned(String(text[range]))
            if !s.isEmpty { sentences.append((s, NSRange(range, in: text))) }
            return true
        }

        guard !sentences.isEmpty else {
            return text.isEmpty ? [] : [ChunkWithParent(
                chunkText: text, chunkIndex: 0, range: NSRange(location: 0, length: (text as NSString).length))]
        }

        var result: [ChunkWithParent] = []
        var windowSentences: [(text: String, range: NSRange)] = []
        var windowTokens = 0
        func flush() {
            guard let first = windowSentences.first, let last = windowSentences.last else { return }
            result.append(ChunkWithParent(
                chunkText: windowSentences.map(\.text).joined(separator: " "),
                chunkIndex: result.count,
                range: NSUnionRange(first.range, last.range)
            ))
        }

        for sentence in sentences {
            let st = tokenCount(sentence.text)

            if windowTokens + st > maxContentTokens, !windowSentences.isEmpty {
                flush()
                // Build overlap: take trailing sentences up to overlapBudget tokens
                var overlap: [(text: String, range: NSRange)] = []
                var overlapTokens = 0
                for s in windowSentences.reversed() {
                    let t = tokenCount(s.text)
                    guard overlapTokens + t <= overlapBudget else { break }
                    overlap.insert(s, at: 0)
                    overlapTokens += t
                }
                windowSentences = overlap
                windowTokens = overlapTokens
            }

            windowSentences.append(sentence)
            windowTokens += st
        }

        flush()
        return result
    }

    // MARK: - Очистка

    /// Приводит текст к виду обучающего корпуса: NFC, без мягких переносов и
    /// пробелов нулевой ширины, любые пробельные символы — одним пробелом.
    /// Неразрывные пробелы и мягкие переносы из веба, FB2 и Word заметно сдвигают вектор.
    nonisolated static func cleaned(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for s in text.precomposedStringWithCanonicalMapping.unicodeScalars
        where s != "\u{00AD}" && s != "\u{200B}" && s != "\u{FEFF}" {
            scalars.append(s)
        }
        return String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Вектор

    /// Токены ровно в том виде, в каком их получает модель.
    func tokenIDs(_ text: String) -> [Int] {
        let content = tokenizer.encode(text: text, addSpecialTokens: false)
        return [Self.bosToken] + content.prefix(Self.maxContentTokens) + [Self.eosToken]
    }

    /// L2-нормированный вектор: косинус двух векторов равен их скалярному произведению.
    /// nil — модель не вернула скрытые состояния.
    /// - Parameter slot: место вектора на диске. nil — диск не нужен (запрос, черновик абзаца).
    func embed(_ text: String, isQuery: Bool = false, slot: VectorSlot? = nil) async -> [Float]? {
        // Чистим только текст пользователя: в префиксе запроса перенос строки нужен.
        let user = Self.cleaned(text)
        let prepared = isQuery ? Self.queryPrefix + user : user
        let key = prepared as NSString
        if let hit = cache.object(forKey: key) {
            // Мог быть посчитан раньше без сохранения
            if let slot { store.save(hit.values, for: prepared, in: slot) }
            return hit.values
        }
        if let slot, let saved = store.vector(for: prepared, in: slot) {
            cache.setObject(Vector(saved), forKey: key)
            return saved
        }

        let ids = tokenIDs(prepared).map(Int32.init)
        let values: [Float]? = await container.perform { context in
            let input = MLXArray(ids).reshaped(1, -1)
            let output = context.model(input, positionIds: nil, tokenTypeIds: nil, attentionMask: nil)
            guard let hidden = output.hiddenStates else { return nil }
            // Нормируем во float32: веса в bfloat16, и там норма заметно теряет точность.
            let last = hidden[0, hidden.dim(1) - 1].asType(.float32)
            return (last / sqrt(sum(last * last))).asArray(Float.self)
        }
        guard let values else { return nil }

        cache.setObject(Vector(values), forKey: key)
        if let slot { store.save(values, for: prepared, in: slot) }
        return values
    }

    // MARK: - Уборка на диске

    /// Книга прочитана целиком: всё, чего нет среди texts, устарело.
    func finishPass(_ slot: VectorSlot, texts: [String]) {
        store.touch(slot.project)
        store.sweep(slot, live: texts.map(Self.cleaned))
    }

    /// Удаляет векторы книг, которых больше нет.
    func keepOnly(_ projects: Set<UUID>) { store.keepOnly(projects) }

    func diskUsage() -> Int { store.sizeOnDisk() }

    func clearCache() {
        store.clear()
        cache.removeAllObjects()
        chunkCache.removeAllObjects()
    }
}

// MARK: - Токенизатор

/// Мост от токенизатора swift-tokenizers к протоколу mlx-swift-lm.
/// Версия пакета закреплена (1.2.0): токены сверены с эталоном Hugging Face.
/// Перед обновлением пакета сверить заново — от токенов зависят векторы.
private nonisolated struct HarrierTokenizer: MLXLMCommon.Tokenizer {
    let base: any Tokenizers.Tokenizer

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        base.encode(text: text, addSpecialTokens: addSpecialTokens)
    }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        base.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }
    func convertTokenToId(_ token: String) -> Int? { base.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { base.convertIdToToken(id) }
    var bosToken: String? { base.bosToken }
    var eosToken: String? { base.eosToken }
    var unknownToken: String? { base.unknownToken }

    /// Эмбеддинг-модели шаблон чата не нужен.
    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        throw CocoaError(.featureUnsupported)
    }
}

private nonisolated struct HarrierTokenizerLoader: TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        HarrierTokenizer(base: try await AutoTokenizer.from(modelFolder: directory))
    }
}
