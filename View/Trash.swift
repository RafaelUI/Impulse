import Foundation
import SwiftData

// MARK: - Корзина
//
// Удалённое хранится 2 месяца. Вместе с текстом для просмотра в корзину кладётся полная копия
// записи (TrashItem.payload), по ней запись возвращается в свой проект с тем же id. Поэтому
// оживают и чужие ссылки на неё: события таймлайна, связи организаций, вложенность.

/// Полная копия удалённой записи.
struct TrashPayload: Codable {

    struct ChapterCopy: Codable {
        let id: UUID, title: String, orderIndex: Int, text: String, textData: Data, notes: String
        let status: String, createdAt: Date, updatedAt: Date, colorLabel: String, tags: [String]
        let characterIDs: [UUID], locationIDs: [UUID]
    }

    struct SceneCopy: Codable {
        let id: UUID, title: String, orderIndex: Int, text: String, notes: String
        let sceneDescription: String, sceneLocations: String, timing: String
        let status: String, createdAt: Date, updatedAt: Date, colorLabel: String, tags: [String]
        let variationsData: Data, activeVariationIndex: Int, roleIDs: [UUID]
    }

    /// Персонаж книги или роль сценария.
    struct PersonCopy: Codable {
        let id: UUID, name: String, age: Int?, role: String, appearance: String, biography: String
        let abilities: String, plotRole: String, photoData: Data?, createdAt: Date, parentID: UUID?
        /// Главы или сцены, где он появляется.
        let appearsIn: [UUID]
        let locationIDs: [UUID]
    }

    struct LocationCopy: Codable {
        let id: UUID, name: String, type: String, shortDescription: String, atmosphere: String
        let geography: String, photoData: Data?, info: String, artifacts: String
        let organizations: String, events: String, parentID: UUID?, childIDs: [UUID]
        let chapterIDs: [UUID], characterIDs: [UUID]
    }

    /// Организация, закон, ресурс или идея. Чего у записи нет, то пусто.
    struct EntryCopy: Codable {
        let id: UUID, name: String, details: String
        var kind = "", second = "", third = ""
        var parentID: UUID? = nil, childIDs: [UUID] = [], characterIDs: [UUID] = [], locationIDs: [UUID] = []
    }

    struct EventCopy: Codable {
        let nodes: [TimelineNode], trackID: UUID, trackTitle: String
    }

    struct TrackCopy: Codable {
        let id: UUID, title: String, content: String, orderIndex: Int, nodesData: Data
    }

    enum Content: Codable {
        case chapter(ChapterCopy), scene(SceneCopy), character(PersonCopy), role(PersonCopy)
        case location(LocationCopy), organization(EntryCopy), law(EntryCopy), resource(EntryCopy), idea(EntryCopy)
        case event(EventCopy), track(TrackCopy)
    }

    let content: Content
}

// MARK: - Копии

extension TrashPayload {
    init(_ c: Chapter) {
        content = .chapter(ChapterCopy(
            id: c.id, title: c.title, orderIndex: c.orderIndex, text: c.text, textData: c.textData, notes: c.notes,
            status: c.statusRawValue, createdAt: c.createdAt, updatedAt: c.updatedAt, colorLabel: c.colorLabel,
            tags: c.tags, characterIDs: (c.characters ?? []).map(\.id), locationIDs: (c.locations ?? []).map(\.id)))
    }

    init(_ s: ScreenScene) {
        content = .scene(SceneCopy(
            id: s.id, title: s.title, orderIndex: s.orderIndex, text: s.text, notes: s.notes,
            sceneDescription: s.sceneDescription, sceneLocations: s.sceneLocations, timing: s.timing,
            status: s.statusRawValue, createdAt: s.createdAt, updatedAt: s.updatedAt, colorLabel: s.colorLabel,
            tags: s.tags, variationsData: s.variationsData, activeVariationIndex: s.activeVariationIndex,
            roleIDs: (s.roles ?? []).map(\.id)))
    }

    init(_ c: Character) {
        content = .character(PersonCopy(
            id: c.id, name: c.name, age: c.age, role: c.role, appearance: c.appearance, biography: c.biography,
            abilities: c.abilities, plotRole: c.plotRole, photoData: c.photoData, createdAt: c.createdAt,
            parentID: c.parentID, appearsIn: (c.appearsInChapters ?? []).map(\.id),
            locationIDs: (c.worldLocations ?? []).map(\.id)))
    }

    init(_ r: ScreenRole) {
        content = .role(PersonCopy(
            id: r.id, name: r.name, age: nil, role: r.role, appearance: r.appearance, biography: r.biography,
            abilities: r.abilities, plotRole: r.plotRole, photoData: r.photoData, createdAt: r.createdAt,
            parentID: nil, appearsIn: (r.appearsInScenes ?? []).map(\.id), locationIDs: []))
    }

    init(nodes: [TimelineNode], of track: TimelineTrack) {
        content = .event(EventCopy(nodes: nodes, trackID: track.id, trackTitle: track.title))
    }

    init(_ t: TimelineTrack) {
        content = .track(TrackCopy(id: t.id, title: t.title, content: t.content, orderIndex: t.orderIndex, nodesData: t.nodesData))
    }

    /// Запись «Мироустройства». `children` — вложенные записи: при удалении они переходят на уровень
    /// выше, а при возврате встают обратно.
    init?(world model: any PersistentModel, children: [UUID]) {
        switch model {
        case let l as WorldLocation:
            content = .location(LocationCopy(
                id: l.id, name: l.name, type: l.type, shortDescription: l.shortDescription, atmosphere: l.atmosphere,
                geography: l.geography, photoData: l.photoData, info: l.info, artifacts: l.artifacts,
                organizations: l.organizations, events: l.events, parentID: l.parentID, childIDs: children,
                chapterIDs: (l.chapters ?? []).map(\.id), characterIDs: (l.characters ?? []).map(\.id)))
        case let s as WorldStructure:
            content = .organization(EntryCopy(id: s.id, name: s.name, details: s.details, kind: s.type,
                                              parentID: s.parentID, childIDs: children,
                                              characterIDs: s.characterIDs, locationIDs: s.locationIDs))
        case let m as MetaphysicsConcept:
            content = .law(EntryCopy(id: m.id, name: m.name, details: m.details, second: m.implications))
        case let r as WorldResource:
            content = .resource(EntryCopy(id: r.id, name: r.name, details: r.details, second: r.rules, third: r.limitations))
        case let c as WorldConcept:
            content = .idea(EntryCopy(id: c.id, name: c.name, details: c.details, kind: c.category))
        default:
            return nil
        }
    }
}

// MARK: - Положить и вернуть

@MainActor
enum Trash {

    /// Кладёт запись в корзину. Саму запись удаляет вызывающий.
    static func put(_ type: TrashItemType, title: String, text: String, payload: TrashPayload?,
                    project: WritingProject?, in context: ModelContext) {
        let item = TrashItem(type: type, projectTitle: project?.title ?? "", title: title, snapshot: text)
        if let project, let payload {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            item.payload = try? encoder.encode(payload)
            item.projectID = project.id
        }
        context.insert(item)
    }

    /// Возвращает запись в проект и убирает её из корзины. false — вернуть нельзя.
    static func restore(_ item: TrashItem, in context: ModelContext) -> Bool {
        guard let projectID = item.projectID, let data = item.payload,
              let payload = try? PropertyListDecoder().decode(TrashPayload.self, from: data),
              let project = try? context.fetch(FetchDescriptor<WritingProject>(predicate: #Predicate { $0.id == projectID })).first
        else { return false }
        restore(payload.content, to: project, in: context)
        context.delete(item)
        try? context.save()
        return true
    }

    private static func restore(_ content: TrashPayload.Content, to project: WritingProject, in context: ModelContext) {
        switch content {
        case .chapter(let c):    restore(c, to: project, in: context)
        case .scene(let c):      restore(c, to: project, in: context)
        case .character(let c):  restoreCharacter(c, to: project, in: context)
        case .role(let c):       restoreRole(c, to: project, in: context)
        case .event(let c):      restore(c, to: project, in: context)
        case .track(let c):      restore(c, to: project, in: context)
        case .location(let c):   restore(c, to: world(of: project, in: context), project: project, in: context)
        case .organization(let c), .law(let c), .resource(let c), .idea(let c):
            restore(c, as: content, to: world(of: project, in: context), in: context)
        }
    }

    private static func world(of project: WritingProject, in context: ModelContext) -> WorldBuilding {
        if let world = project.worldBuilding { return world }
        let world = WorldBuilding()
        context.insert(world)
        project.worldBuilding = world
        return world
    }

    // Во всех функциях ниже: если запись с таким id уже есть (вернули на другом Mac), вторую не создаём.

    private static func restore(_ c: TrashPayload.ChapterCopy, to project: WritingProject, in context: ModelContext) {
        let chapters = project.chapters ?? []
        guard !chapters.contains(where: { $0.id == c.id }) else { return }
        // Прежнее место заняли — раздвигаем
        if chapters.contains(where: { $0.orderIndex == c.orderIndex }) {
            for other in chapters where other.orderIndex >= c.orderIndex { other.orderIndex += 1 }
        }
        let chapter = Chapter(title: c.title, orderIndex: c.orderIndex)
        context.insert(chapter)
        chapter.id = c.id
        chapter.text = c.text
        chapter.textData = c.textData
        chapter.notes = c.notes
        chapter.statusRawValue = c.status
        chapter.createdAt = c.createdAt
        chapter.updatedAt = c.updatedAt
        chapter.colorLabel = c.colorLabel
        chapter.tags = c.tags
        project.chapters = chapters + [chapter]
        chapter.characters = (project.characters ?? []).filter { c.characterIDs.contains($0.id) }
        chapter.locations = (project.worldBuilding?.locations ?? []).filter { c.locationIDs.contains($0.id) }
    }

    private static func restore(_ c: TrashPayload.SceneCopy, to project: WritingProject, in context: ModelContext) {
        let scenes = project.scenes ?? []
        guard !scenes.contains(where: { $0.id == c.id }) else { return }
        if scenes.contains(where: { $0.orderIndex == c.orderIndex }) {
            for other in scenes where other.orderIndex >= c.orderIndex { other.orderIndex += 1 }
        }
        let scene = ScreenScene(title: c.title, orderIndex: c.orderIndex)
        context.insert(scene)
        scene.id = c.id
        scene.text = c.text
        scene.notes = c.notes
        scene.sceneDescription = c.sceneDescription
        scene.sceneLocations = c.sceneLocations
        scene.timing = c.timing
        scene.statusRawValue = c.status
        scene.createdAt = c.createdAt
        scene.updatedAt = c.updatedAt
        scene.colorLabel = c.colorLabel
        scene.tags = c.tags
        scene.variationsData = c.variationsData
        scene.activeVariationIndex = c.activeVariationIndex
        project.scenes = scenes + [scene]
        scene.roles = (project.screenRoles ?? []).filter { c.roleIDs.contains($0.id) }
    }

    private static func restoreCharacter(_ c: TrashPayload.PersonCopy, to project: WritingProject, in context: ModelContext) {
        let characters = project.characters ?? []
        guard !characters.contains(where: { $0.id == c.id }) else { return }
        let character = Character(name: c.name, role: c.role, age: c.age)
        context.insert(character)
        character.id = c.id
        character.appearance = c.appearance
        character.biography = c.biography
        character.abilities = c.abilities
        character.plotRole = c.plotRole
        character.photoData = c.photoData
        character.createdAt = c.createdAt
        character.parentID = c.parentID
        project.characters = characters + [character]
        character.appearsInChapters = (project.chapters ?? []).filter { c.appearsIn.contains($0.id) }
        character.worldLocations = (project.worldBuilding?.locations ?? []).filter { c.locationIDs.contains($0.id) }
    }

    private static func restoreRole(_ c: TrashPayload.PersonCopy, to project: WritingProject, in context: ModelContext) {
        let roles = project.screenRoles ?? []
        guard !roles.contains(where: { $0.id == c.id }) else { return }
        let role = ScreenRole(name: c.name, role: c.role)
        context.insert(role)
        role.id = c.id
        role.appearance = c.appearance
        role.biography = c.biography
        role.abilities = c.abilities
        role.plotRole = c.plotRole
        role.photoData = c.photoData
        role.createdAt = c.createdAt
        project.screenRoles = roles + [role]
        role.appearsInScenes = (project.scenes ?? []).filter { c.appearsIn.contains($0.id) }
    }

    private static func restore(_ c: TrashPayload.LocationCopy, to world: WorldBuilding, project: WritingProject, in context: ModelContext) {
        let locations = world.locations ?? []
        guard !locations.contains(where: { $0.id == c.id }) else { return }
        let location = WorldLocation(name: c.name)
        context.insert(location)
        location.id = c.id
        location.type = c.type
        location.shortDescription = c.shortDescription
        location.atmosphere = c.atmosphere
        location.geography = c.geography
        location.photoData = c.photoData
        location.info = c.info
        location.artifacts = c.artifacts
        location.organizations = c.organizations
        location.events = c.events
        location.parentID = c.parentID
        world.locations = locations + [location]
        location.chapters = (project.chapters ?? []).filter { c.chapterIDs.contains($0.id) }
        location.characters = (project.characters ?? []).filter { c.characterIDs.contains($0.id) }
        // Вложенные возвращаем внутрь, только если их с тех пор никуда не переставили
        let ancestors = WorldTree.ancestors(of: c.id, in: world.locations ?? []) { $0.parentID }
        for child in locations where c.childIDs.contains(child.id) && child.parentID == c.parentID && !ancestors.contains(child.id) {
            child.parentID = c.id
        }
    }

    private static func restore(_ c: TrashPayload.EntryCopy, as content: TrashPayload.Content, to world: WorldBuilding, in context: ModelContext) {
        switch content {
        case .organization:
            let all = world.structures ?? []
            guard !all.contains(where: { $0.id == c.id }) else { return }
            let item = WorldStructure(name: c.name, type: c.kind)
            context.insert(item)
            item.id = c.id
            item.details = c.details
            item.parentID = c.parentID
            item.characterIDs = c.characterIDs
            item.locationIDs = c.locationIDs
            world.structures = all + [item]
            let ancestors = WorldTree.ancestors(of: c.id, in: world.structures ?? []) { $0.parentID }
            for child in all where c.childIDs.contains(child.id) && child.parentID == c.parentID && !ancestors.contains(child.id) {
                child.parentID = c.id
            }
        case .law:
            let all = world.metaphysics ?? []
            guard !all.contains(where: { $0.id == c.id }) else { return }
            let item = MetaphysicsConcept(name: c.name)
            context.insert(item)
            item.id = c.id
            item.details = c.details
            item.implications = c.second
            world.metaphysics = all + [item]
        case .resource:
            let all = world.resources ?? []
            guard !all.contains(where: { $0.id == c.id }) else { return }
            let item = WorldResource(name: c.name)
            context.insert(item)
            item.id = c.id
            item.details = c.details
            item.rules = c.second
            item.limitations = c.third
            world.resources = all + [item]
        case .idea:
            let all = world.concepts ?? []
            guard !all.contains(where: { $0.id == c.id }) else { return }
            let item = WorldConcept(name: c.name)
            context.insert(item)
            item.id = c.id
            item.details = c.details
            item.category = c.kind
            world.concepts = all + [item]
        default:
            break
        }
    }

    private static func restore(_ c: TrashPayload.EventCopy, to project: WritingProject, in context: ModelContext) {
        let tracks = project.timelineTracks ?? []
        let track: TimelineTrack
        if let existing = tracks.first(where: { $0.id == c.trackID }) {
            track = existing
        } else {
            // Линию тоже удалили — возвращаем событие на новую с тем же названием
            track = TimelineTrack(title: c.trackTitle, orderIndex: (tracks.map(\.orderIndex).max() ?? -1) + 1)
            context.insert(track)
            track.id = c.trackID
            project.timelineTracks = tracks + [track]
        }
        let known = Set(track.nodes.map(\.id))
        track.nodes += c.nodes.filter { !known.contains($0.id) }
    }

    private static func restore(_ c: TrashPayload.TrackCopy, to project: WritingProject, in context: ModelContext) {
        let tracks = project.timelineTracks ?? []
        if let existing = tracks.first(where: { $0.id == c.id }) {
            // Линию успело вернуть одно из её событий — добавляем остальные
            let known = Set(existing.nodes.map(\.id))
            let nodes = (try? JSONDecoder().decode([TimelineNode].self, from: c.nodesData)) ?? []
            existing.nodes += nodes.filter { !known.contains($0.id) }
            return
        }
        if tracks.contains(where: { $0.orderIndex == c.orderIndex }) {
            for other in tracks where other.orderIndex >= c.orderIndex { other.orderIndex += 1 }
        }
        let track = TimelineTrack(title: c.title, orderIndex: c.orderIndex)
        context.insert(track)
        track.id = c.id
        track.content = c.content
        track.nodesData = c.nodesData
        project.timelineTracks = tracks + [track]
    }
}
