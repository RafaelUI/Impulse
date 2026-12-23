import Foundation
import SwiftData

// MARK: - Снимки удалённых глав
//
// Снимок связан с главой только через её id, поэтому сам вместе с главой не удаляется.
// Удаляем его через 2 месяца после пропажи главы — тогда же, когда глава уходит из корзины:
// до этого снимок может пригодиться.
//
// Отсчёт идёт с того дня, когда мы впервые увидели снимок без главы, а не с даты снимка.
// На новом Mac iCloud может загрузить снимки раньше глав, и тогда все они на время
// выглядят лишними. Удалить их в этот момент — значит стереть их на всех устройствах.

enum OrphanSnapshots {

    private static let storageKey = "orphanSnapshotsFirstSeen"
    private static let keepDays = 60.0

    static func purge(in context: ModelContext, now: Date = Date(), defaults: UserDefaults = .standard) {
        // Только id: каждый снимок хранит полный текст главы, а каждая глава — свой
        var snapshots = FetchDescriptor<ChapterSnapshot>()
        snapshots.propertiesToFetch = [\.chapterID]
        var chapters = FetchDescriptor<Chapter>()
        chapters.propertiesToFetch = [\.id]
        guard let snapshotOwners = try? context.fetch(snapshots).map(\.chapterID),
              let existing = try? context.fetch(chapters).map(\.id) else { return }

        let orphans = Set(snapshotOwners).subtracting(existing)
        let known = defaults.dictionary(forKey: storageKey) as? [String: Double] ?? [:]
        // Глава нашлась (догрузилась из iCloud) — из списка она выпадает, отсчёт начнётся заново
        var firstSeen: [String: Double] = [:]
        var expired: [UUID] = []
        for id in orphans {
            let seen = known[id.uuidString] ?? now.timeIntervalSince1970
            if now.timeIntervalSince1970 - seen >= keepDays * 86_400 {
                expired.append(id)
            } else {
                firstSeen[id.uuidString] = seen
            }
        }
        if !expired.isEmpty {
            let old = FetchDescriptor<ChapterSnapshot>(predicate: #Predicate { expired.contains($0.chapterID) })
            for snapshot in (try? context.fetch(old)) ?? [] { context.delete(snapshot) }
            try? context.save()
        }
        defaults.set(firstSeen, forKey: storageKey)
    }
}
