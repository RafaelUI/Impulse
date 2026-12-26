import Foundation
import SwiftData

// MARK: - Версии главы
//
// Раз в полчаса работы сохраняем снимок главы: его можно вернуть в настройках, в «Истории глав».
// Вызывается из обоих редакторов, обычного и окна фокуса, поэтому время последнего снимка общее.

@MainActor
enum ChapterVersions {
    private static let interval: TimeInterval = 30 * 60
    private static let limit = 50
    private static var latest: [UUID: Date] = [:]

    static func recordIfNeeded(_ chapter: Chapter, in context: ModelContext) {
        guard !chapter.text.isEmpty else { return }
        let id = chapter.id
        let now = Date()
        if let last = latest[id] ?? latestDate(id, in: context), now.timeIntervalSince(last) < interval {
            latest[id] = last
            return
        }

        let snapshot = ChapterSnapshot(chapterID: id, chapterTitle: chapter.title, content: chapter.text)
        snapshot.textData = chapter.textData
        context.insert(snapshot)
        try? context.save()
        latest[id] = now

        // Оставляем не больше 50 снимков на главу
        let all = FetchDescriptor<ChapterSnapshot>(
            predicate: #Predicate { $0.chapterID == id },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        guard let total = try? context.fetchCount(all), total > limit,
              let snapshots = try? context.fetch(all) else { return }
        for old in snapshots.dropFirst(limit) { context.delete(old) }
        try? context.save()
    }

    private static func latestDate(_ id: UUID, in context: ModelContext) -> Date? {
        var descriptor = FetchDescriptor<ChapterSnapshot>(
            predicate: #Predicate { $0.chapterID == id },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first?.createdAt
    }
}
