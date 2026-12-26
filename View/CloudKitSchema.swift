#if DEBUG
import AppKit
import CoreData
import SwiftData

// MARK: - Схема iCloud (только для разработки)
//
// CloudKit создаёт поле в базе разработки, лишь когда в него впервые что-то записали. Поэтому
// редкие поля (фото, копия в корзине) могут не попасть в схему, а без них у пользователей
// App Store не синхронизируется вся запись. Здесь схема строится по моделям сразу целиком.
//
// Запуск: схема Xcode «Impulse — схема iCloud», ⌘R. Потом в CloudKit Console нажать
// Deploy Schema Changes. Нужно каждый раз, когда в моделях появились новые поля.
// Работает на временной базе: книги не открываются и не меняются.

enum CloudKitSchema {
    static let variable = "IMPULSE_INIT_CLOUDKIT_SCHEMA"

    /// Если приложение запущено ради схемы — выгружает её и завершает работу.
    /// «1» — выгрузить, «check» — только проверить, ничего не отправляя.
    static func runIfRequested(_ types: [any PersistentModel.Type], container id: String) {
        guard let mode = ProcessInfo.processInfo.environment[variable], !mode.isEmpty else { return }
        let isCheck = mode == "check"
        do {
            try initialize(types, container: id, options: isCheck ? [.dryRun, .printSchema] : [])
            print("☁️ Схема iCloud: \(isCheck ? "проверена, ничего не отправлено" : "выгружена в базу разработки")")
            if !isCheck {
                show("Схема iCloud выгружена",
                     "Теперь откройте CloudKit Console, выберите контейнер \(id) и нажмите Deploy Schema Changes.")
            }
            exit(0)
        } catch {
            print("☁️ Схема iCloud: ошибка \(error)")
            if !isCheck { show("Не получилось выгрузить схему", "\(error)") }
            exit(1)
        }
    }

    private static func initialize(_ types: [any PersistentModel.Type], container id: String,
                                   options: NSPersistentCloudKitContainerSchemaInitializationOptions) throws {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: types) else {
            throw CocoaError(.persistentStoreIncompatibleSchema)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cloudkit-schema-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let description = NSPersistentStoreDescription(url: folder.appendingPathComponent("schema.store"))
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: id)
        description.shouldAddStoreAsynchronously = false

        let container = NSPersistentCloudKitContainer(name: "Impulse", managedObjectModel: model)
        container.persistentStoreDescriptions = [description]
        var failure: Error?
        container.loadPersistentStores { _, error in failure = error }
        if let failure { throw failure }

        try container.initializeCloudKitSchema(options: options)
        for store in container.persistentStoreCoordinator.persistentStores {
            try container.persistentStoreCoordinator.remove(store)
        }
    }

    private static func show(_ title: String, _ text: String) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}
#endif
