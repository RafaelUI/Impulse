import Foundation
import CryptoKit
import SQLite3

// MARK: - Хранилище векторов на диске
//
// Нужно, чтобы после перезапуска не читать всю книгу моделью заново. Это кэш: потерять его
// не страшно, а вот дать ему расти без предела нельзя. Отсюда правила.
//
//  Что хранится   Только векторы текущего текста книг. Запросы и глава, которую прямо сейчас
//                 пишут, на диск не попадают.
//  Обновление     Ключ — хеш текста. Поправили абзац — у нового текста новый ключ, старая
//                 запись становится мусором.
//  Уборка         После полного прохода по книге известны все живые ключи; остальные записи
//                 этой книги удаляются (sweep). Мусора не бывает больше 10 % или 50 записей.
//  Удаление книги Вместе с ней уходят и её векторы, даже если её удалили на другом Mac (keepOnly).
//  Забытые книги  Не открывали 90 дней — векторы удаляются.
//  Потолок        200 МБ на всё. Выше — уходят книги, которые дольше всех не открывали.
//                 Проверяется и во время работы, а не только при запуске.
//  Мало места     Меньше 1 ГБ на диске — запись останавливается.
//  Сбои           SQLite переживает падение посреди записи и вторую копию приложения.
//                 Повреждённый файл удаляется и создаётся заново. macOS может стереть папку
//                 Caches в любой момент — это замечаем и открываем новый файл.
//
// Любая ошибка здесь означает «вектора нет»: приложение посчитает его само.
// Не потокобезопасно: пользуется им только актор HarrierEmbedder.

/// Где лежит вектор: чья книга и что за текст.
nonisolated struct VectorSlot: Sendable {
    enum Kind: Int32, Sendable {
        case passage = 0    // отрывок для «Похожих мест» и «Связанного»
        case chunk   = 1    // фрагмент для поиска
        case card    = 2    // карточка персонажа
    }
    let project: UUID
    let kind: Kind
    /// false — читать можно, а записывать не надо (черновик, который сейчас меняется).
    var writes = true
}

nonisolated final class VectorStore {

    struct Limits {
        var maxBytes = 200 * 1024 * 1024
        var maxIdleDays = 90
        var minFreeDisk = 1024 * 1024 * 1024
        /// Через сколько записей перепроверять потолок и место на диске.
        var checkEvery = 1_000
    }

    private let folder: URL
    private let url: URL
    private let dimension: Int
    private let limits: Limits
    private let today: () -> Int

    private var db: OpaquePointer?
    private var selectVector: OpaquePointer?
    private var insertVector: OpaquePointer?
    private var projectIDs: [UUID: Int64] = [:]
    private var writesSinceCheck = 0
    private var retryOpenAfter = Date.distantPast
    private var retryWriteAfter = Date.distantPast

    /// - Parameter fingerprint: отпечаток модели. У другой модели и векторы другие,
    ///   поэтому файл прежней модели удаляется целиком.
    init(folder: URL, fingerprint: String, dimension: Int, limits: Limits = Limits(),
         today: @escaping () -> Int = { Int(Date().timeIntervalSince1970 / 86_400) }) {
        self.folder = folder
        self.dimension = dimension
        self.limits = limits
        self.today = today
        url = folder.appendingPathComponent(fingerprint + ".sqlite")

        let old = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in old where !file.lastPathComponent.hasPrefix(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
        if ready() { enforceLimits() }
    }

    deinit { close() }

    // MARK: Чтение и запись

    func vector(for text: String, in slot: VectorSlot) -> [Float]? {
        guard ready(), let project = projectID(slot.project), let statement = selectVector else { return nil }
        defer { sqlite3_reset(statement) }
        bind(statement, project, slot.kind, Self.key(text))
        let code = sqlite3_step(statement)
        guard code == SQLITE_ROW else { check(code); return nil }
        if let blob = sqlite3_column_blob(statement, 0),
           Int(sqlite3_column_bytes(statement, 0)) == dimension * 2 {
            let vector = (0..<dimension).map {
                Float(blob.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) / 32767
            }
            // SQLite не проверяет сами данные, а длина вектора обязана быть 1
            if abs(vector.reduce(0) { $0 + $1 * $1 } - 1) < 0.01 { return vector }
        }
        check(SQLITE_CORRUPT)
        return nil
    }

    /// Вектор L2-нормирован, все числа лежат в [-1, 1], поэтому хватает Int16:
    /// косинус меняется не больше чем в четвёртом знаке, а места уходит вдвое меньше.
    func save(_ vector: [Float], for text: String, in slot: VectorSlot) {
        guard slot.writes, vector.count == dimension, Date() >= retryWriteAfter,
              ready(), let project = projectID(slot.project), let statement = insertVector else { return }
        let packed = vector.map { Int16((max(-1, min(1, $0)) * 32767).rounded()) }
        bind(statement, project, slot.kind, Self.key(text))
        _ = packed.withUnsafeBytes {
            sqlite3_bind_blob(statement, 4, $0.baseAddress, Int32($0.count), Self.transient)
        }
        let code = sqlite3_step(statement)
        sqlite3_reset(statement)
        guard check(code), sqlite3_changes(db) > 0 else { return }
        writesSinceCheck += 1
        if writesSinceCheck >= limits.checkEvery { enforceLimits() }
    }

    // MARK: Уборка

    /// Удаляет векторы книги, которых нет среди живых текстов. Вызывать только после
    /// полного прохода по книге: иначе удалятся и нужные.
    func sweep(_ slot: VectorSlot, live texts: [String]) {
        guard ready(), let project = projectID(slot.project) else { return }
        let live = Set(texts.map(Self.key))
        var stale: [Data] = []
        query("SELECT key FROM vectors WHERE project = \(project) AND kind = \(slot.kind.rawValue)") { row in
            guard let blob = sqlite3_column_blob(row, 0) else { return }
            let key = Data(bytes: blob, count: Int(sqlite3_column_bytes(row, 0)))
            if !live.contains(key) { stale.append(key) }
        }
        // Несколько лишних записей дешевле, чем удалять после каждой паузы в наборе
        guard stale.count > max(50, live.count / 10) else { return }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM vectors WHERE project = ?1 AND kind = ?2 AND key = ?3",
                                 -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        guard run("BEGIN IMMEDIATE") else { return }
        for key in stale {
            bind(statement, project, slot.kind, key)
            sqlite3_step(statement)
            sqlite3_reset(statement)
        }
        run("COMMIT")
        releaseSpace()
    }

    /// Оставляет векторы только этих книг.
    func keepOnly(_ projects: Set<UUID>) {
        guard ready() else { return }
        let gone = storedProjects().filter { !projects.contains($0.uuid) }
        guard !gone.isEmpty else { return }
        gone.forEach { deleteProject($0.id) }
        releaseSpace()
    }

    func clear() {
        close()
        removeFiles()
        retryOpenAfter = .distantPast
        retryWriteAfter = .distantPast
    }

    /// Сколько занято на диске на самом деле, вместе со служебными файлами SQLite.
    func sizeOnDisk() -> Int {
        guard db != nil else { return fileSizes() }
        run("PRAGMA wal_checkpoint(TRUNCATE)")
        return isEmpty ? 0 : fileSizes()
    }

    private var isEmpty: Bool {
        var found = false
        query("SELECT 1 FROM vectors LIMIT 1") { _ in found = true }
        return !found
    }

    private func enforceLimits() {
        writesSinceCheck = 0
        var changed = false
        for project in storedProjects() where today() - project.used > limits.maxIdleDays {
            deleteProject(project.id)
            changed = true
        }
        // Последнюю открытую книгу не трогаем: она нужна прямо сейчас
        for project in storedProjects().sorted(by: { $0.used < $1.used }).dropLast() {
            guard liveBytes() > limits.maxBytes else { break }
            deleteProject(project.id)
            changed = true
        }
        if changed { releaseSpace() }

        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let free = values?.volumeAvailableCapacityForImportantUsage ?? .max
        if liveBytes() > limits.maxBytes || free < Int64(limits.minFreeDisk) {
            retryWriteAfter = Date().addingTimeInterval(600)
        }
    }

    // MARK: Книги

    private func projectID(_ uuid: UUID) -> Int64? {
        if let id = projectIDs[uuid] { return id }
        // Первая встреча с книгой за этот запуск — отмечаем, что ею пользуются
        run("""
            INSERT INTO projects(uuid, used) VALUES('\(uuid.uuidString)', \(today()))
            ON CONFLICT(uuid) DO UPDATE SET used = excluded.used
            """)
        query("SELECT id FROM projects WHERE uuid = '\(uuid.uuidString)'") {
            projectIDs[uuid] = sqlite3_column_int64($0, 0)
        }
        return projectIDs[uuid]
    }

    /// Приложение могут не закрывать неделями, поэтому дату обновляет каждый проход по книге.
    func touch(_ uuid: UUID) {
        guard ready(), let id = projectID(uuid) else { return }
        run("UPDATE projects SET used = \(today()) WHERE id = \(id) AND used <> \(today())")
    }

    private func storedProjects() -> [(id: Int64, uuid: UUID, used: Int)] {
        var result: [(id: Int64, uuid: UUID, used: Int)] = []
        query("SELECT id, uuid, used FROM projects") { row in
            guard let text = sqlite3_column_text(row, 1), let uuid = UUID(uuidString: String(cString: text))
            else { return }
            result.append((sqlite3_column_int64(row, 0), uuid, Int(sqlite3_column_int64(row, 2))))
        }
        return result
    }

    private func deleteProject(_ id: Int64) {
        guard run("BEGIN IMMEDIATE") else { return }
        run("DELETE FROM vectors WHERE project = \(id)")
        run("DELETE FROM projects WHERE id = \(id)")
        run("COMMIT")
        projectIDs = projectIDs.filter { $0.value != id }
    }

    // MARK: Файл

    /// Открывает базу, если она закрыта или её файл стёрла система.
    private func ready() -> Bool {
        if db != nil {
            if FileManager.default.fileExists(atPath: url.path) { return true }
            close()
        }
        guard Date() >= retryOpenAfter else { return false }
        if open() { return true }
        // Не открылась — вероятно, повреждена. Кэш не жалко: создаём заново.
        close()
        removeFiles()
        if open() { return true }
        close()
        retryOpenAfter = Date().addingTimeInterval(60)
        return false
    }

    private func open() -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX,
                              nil) == SQLITE_OK else { return false }
        sqlite3_busy_timeout(db, 1_000)     // вторая копия приложения
        retryWriteAfter = .distantPast      // пауза относилась к прежнему файлу
        // page_size и auto_vacuum действуют, только если заданы до создания таблиц
        return run("""
            PRAGMA page_size = 8192;
            PRAGMA auto_vacuum = INCREMENTAL;
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA journal_size_limit = 4194304;
            CREATE TABLE IF NOT EXISTS projects(id INTEGER PRIMARY KEY AUTOINCREMENT, uuid TEXT UNIQUE NOT NULL, used INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS vectors(project INTEGER NOT NULL, kind INTEGER NOT NULL, key BLOB NOT NULL,
                data BLOB NOT NULL, PRIMARY KEY(project, kind, key));
            """, recovers: false)
            && sqlite3_prepare_v2(db, "SELECT data FROM vectors WHERE project = ?1 AND kind = ?2 AND key = ?3",
                                  -1, &selectVector, nil) == SQLITE_OK
            && sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO vectors(project, kind, key, data) VALUES(?1, ?2, ?3, ?4)",
                                  -1, &insertVector, nil) == SQLITE_OK
    }

    private func close() {
        sqlite3_finalize(selectVector)
        sqlite3_finalize(insertVector)
        selectVector = nil
        insertVector = nil
        sqlite3_close_v2(db)
        db = nil
        projectIDs = [:]
    }

    private var files: [URL] {
        ["", "-wal", "-shm"].map { URL(fileURLWithPath: url.path + $0) }
    }

    private func removeFiles() {
        files.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    private func fileSizes() -> Int {
        files.reduce(0) { sum, file in
            // Новый URL каждый раз: у старого размер закэширован
            sum + ((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
    }

    /// Место под данными без уже освобождённых страниц.
    private func liveBytes() -> Int {
        var pages = 0
        query("SELECT (SELECT page_count FROM pragma_page_count()) - (SELECT freelist_count FROM pragma_freelist_count())") {
            pages = Int(sqlite3_column_int64($0, 0))
        }
        return pages * 8192
    }

    /// Возвращает место системе: сам по себе DELETE файл не уменьшает.
    private func releaseSpace() {
        run("PRAGMA incremental_vacuum")
        run("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    // MARK: SQLite

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func key(_ text: String) -> Data {
        Data(SHA256.hash(data: Data(text.utf8)).prefix(16))
    }

    private func bind(_ statement: OpaquePointer?, _ project: Int64, _ kind: VectorSlot.Kind, _ key: Data) {
        sqlite3_bind_int64(statement, 1, project)
        sqlite3_bind_int(statement, 2, kind.rawValue)
        _ = key.withUnsafeBytes {
            sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32($0.count), Self.transient)
        }
    }

    @discardableResult
    private func run(_ sql: String, recovers: Bool = true) -> Bool {
        let code = sqlite3_exec(db, sql, nil, nil, nil)
        return recovers ? check(code) : code == SQLITE_OK
    }

    private func query(_ sql: String, row: (OpaquePointer) -> Void) {
        var statement: OpaquePointer?
        guard check(sqlite3_prepare_v2(db, sql, -1, &statement, nil)), let statement else { return }
        defer { sqlite3_finalize(statement) }
        var code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            row(statement)
            code = sqlite3_step(statement)
        }
        check(code)
    }

    @discardableResult
    private func check(_ code: Int32) -> Bool {
        switch code & 0xFF {
        case SQLITE_OK, SQLITE_ROW, SQLITE_DONE:
            return true
        case SQLITE_CORRUPT, SQLITE_NOTADB:
            // Соединение пока не закрываем: вызвавший ещё держит свой запрос.
            // Следующее обращение увидит, что файла нет, и откроет новый.
            removeFiles()
        case SQLITE_FULL, SQLITE_IOERR, SQLITE_READONLY:
            retryWriteAfter = Date().addingTimeInterval(600)
        default:
            break       // SQLITE_BUSY: файл занят другой копией — просто пропускаем
        }
        return false
    }

    // MARK: Отпечаток модели

    /// Конфиг, размер и хвост файла весов. Меняется при любой замене модели.
    static func fingerprint(ofModelAt directory: URL) -> String {
        var hash = SHA256()
        if let config = try? Data(contentsOf: directory.appendingPathComponent("config.json")) {
            hash.update(data: config)
        }
        if let file = try? FileHandle(forReadingFrom: directory.appendingPathComponent("model.safetensors")),
           let size = try? file.seekToEnd() {
            hash.update(data: Data("\(size)".utf8))
            try? file.seek(toOffset: size > 262_144 ? size - 262_144 : 0)
            if let tail = try? file.readToEnd() { hash.update(data: tail) }
            try? file.close()
        }
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
